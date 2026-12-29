"""Prove that real boundary checks reject indirect coupling in the checked-out modules."""
import csv
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]


class Boundaries(unittest.TestCase):
    def test_detects_writes_callbacks_and_slots_but_skips_data_and_declarations(self):
        with tempfile.TemporaryDirectory() as folder:
            tree = Path(folder)
            shutil.copytree(ROOT / "doom/modules", tree / "doom/modules",
                            ignore=shutil.ignore_patterns("*.elc", "*.eln"))
            shutil.copyfile(ROOT / "doom/config.el", tree / "doom/config.el")
            (tree / "test/unit").mkdir(parents=True)
            # Load no fixtures. Parse these forms with the production inventory reader.
            (tree / "doom/modules/tools/example.el").write_text("""
(defvar workbench-cc--data)
(load! "../workflows/example")
(require 'workbench-example-view)
(autoload 'workbench-example-view "../workflows/example")
(with-eval-after-load 'workbench-example-view
  (workbench-example-cycle))
(defun workbench-example (session)
  (ignore '(workbench-delivery-render) 'workbench/open-slides)
  (add-hook 'after-save-hook #'workbench-delivery-render)
  (workbench-view-bind-keys map '((("RET" [return]) workbench-delivery-inspect)))
  (funcall 'workbench/open-knot)
  (setq workbench-cc--data (copy-tree workbench-repos--statuses))
  (setf (workbench-knot--model session) nil
        (workbench-knot--wheel session) nil)
  (cl-incf (workbench-knot--zoom session)))
""", encoding="utf-8")
            with (tree / "doom/modules/tools/canvas-png.el").open("a", encoding="utf-8") as stream:
                stream.write('(load! "canvas-ui")\n')
            with (tree / "doom/modules/workflows/home-canvas.el").open("a", encoding="utf-8") as stream:
                stream.write("""
(defun workbench-example-home-render ()
  (add-hook 'after-save-hook #'workbench-repos-refresh)
  (ignore workbench--workspace-destinations)
  (setq workbench--recent-projects nil))
""")
            with (tree / "doom/modules/workflows/home-art.el").open("a", encoding="utf-8") as stream:
                stream.write("(defun workbench-example-art () (ignore workbench-cc--data))\n")
            (tree / "doom/modules/workflows/example.el").write_text("""
(provide 'workbench-example-view)
(defun workbench-example-view ()
  (workbench-example-cycle)
  (push "A" workbench-delivery--open-flows)
  (setq workbench-panel--image nil workbench-cc-canvas--image nil
        workbench-canvas--displayed nil)
  (run-hooks 'workbench-knot-snapshot-installed-hook)
  (setf (plist-get workbench-jira--cache :tickets) nil)
  (setq workbench-slide-library--query "" workbench-slide-library--pages nil
        workbench-slide-library--offset 0 workbench-slide-library--rows nil)
  (puthash 'example nil workbench-async--processes))
""", encoding="utf-8")
            (tree / "doom/modules/workflows/cycle.el").write_text("""
(defun workbench-example-cycle () (workbench-example-view))
""", encoding="utf-8")
            # None of these paths involves a direct function call. The callback
            # and require close a loop only when the cross-file write is included.
            (tree / "doom/modules/workflows/first.el").write_text("""
(defvar workbench-example-cache nil)
(add-hook 'post-command-hook #'workbench-example-notify)
""", encoding="utf-8")
            (tree / "doom/modules/workflows/second.el").write_text("""
(require 'workbench-example-store)
(defun workbench-example-notify () (ignore workbench-example-constant))
""", encoding="utf-8")
            (tree / "doom/modules/workflows/third.el").write_text("""
(defun workbench-example-publish () (setq workbench-example-cache t))
(provide 'workbench-example-store)
""", encoding="utf-8")
            (tree / "doom/modules/workflows/fourth.el").write_text("""
(defconst workbench-example-constant 4)
(defun workbench-example-consume () (workbench-example-notify))
""", encoding="utf-8")
            subprocess.run([sys.executable, "-I", HERE / "map.py", "out"], cwd=tree,
                           stdout=subprocess.PIPE, check=True)
            modules = tree / "doom/modules"
            with (tree / "out/modules.csv").open(encoding="utf-8") as stream:
                inventory = {row["module"]: row for row in csv.DictReader(stream)}
                self.assertEqual({str(path.relative_to(modules)) for path in modules.rglob("*.el")},
                                 set(inventory))
            check = subprocess.run([sys.executable, "-I", HERE / "boundaries.py", "out"],
                                   cwd=tree, capture_output=True, text=True)
            self.assertNotEqual(0, check.returncode)
            for name in ("workbench-delivery-render", "workbench-delivery-inspect",
                         "workbench/open-knot", "workbench-cc--data",
                         "workbench-repos--statuses", "workbench-knot--model", "workbench-jira--cache",
                         "workbench-async--processes", "workbench-knot-snapshot-installed-hook",
                         "Upward load! from tools/example.el to workflows/example.el",
                         "Upward require from tools/example.el to workflows/example.el",
                         "Upward autoload from tools/example.el to workflows/example.el",
                         "Upward with-eval-after-load from tools/example.el to workflows/example.el",
                         "tools/canvas-png.el reaches tools/canvas-ui.el",
                         "home-canvas reaches", "workflows/repos.el",
                         "home-canvas accesses workbench--workspace-destinations",
                         "home-art accesses workbench-cc--data",
                         "Unexpected writer of workbench--recent-projects",
                         "Unexpected writer of workbench-knot--wheel",
                         "Unexpected writer of workbench-delivery--open-flows",
                         "Unexpected writer of workbench-panel--image",
                         "Unexpected writer of workbench-cc-canvas--image",
                         "Unexpected writer of workbench-canvas--displayed",
                         "Unexpected writer of workbench-knot--zoom",
                         "Unexpected writer of workbench-slide-library--query",
                         "Unexpected writer of workbench-slide-library--pages",
                         "Unexpected writer of workbench-slide-library--offset",
                         "Unexpected writer of workbench-slide-library--rows",
                         "New direct cycle involving workflows/cycle.el",
                         "Control cycle involving workflows/first.el, workflows/second.el, workflows/third.el",
                         "State reference cycle involving workflows/first.el, workflows/fourth.el, "
                         "workflows/second.el, workflows/third.el"):
                self.assertIn(name, check.stderr)
            self.assertEqual(1, check.stderr.count("cycle involving workflows/cycle.el, workflows/example.el"))
            first, second, third, fourth = (inventory[f"workflows/{n}.el"]
                                             for n in ("first", "second", "third", "fourth"))
            self.assertFalse(any(row["cycle_group"] for row in (first, second, third, fourth)))
            self.assertTrue(first["control_cycle_group"])
            self.assertFalse(fourth["control_cycle_group"])
            self.assertTrue(fourth["reference_cycle_group"])
            self.assertEqual(second["reference_cycle_group"], fourth["reference_cycle_group"])
            self.assertNotIn("workbench/open-slides", check.stderr)
            with (tree / "out/loads.csv").open(encoding="utf-8") as stream:
                lazy = {row["callee_module"] for row in csv.DictReader(stream)
                        if row["kind"] == "autoload" and row["caller_module"] == "config.el"}
                self.assertTrue({"workflows/links-feature.el", "workflows/links-resume.el"} <= lazy)
            with (tree / "out/callbacks.csv").open(encoding="utf-8") as stream:
                self.assertTrue(any(row["caller_module"] == "config.el" and
                                    row["callee"] == "workbench-web-display-in-workspace"
                                    for row in csv.DictReader(stream)))
            with (tree / "doom/modules/tools/example.el").open("a", encoding="utf-8") as stream:
                stream.write("(defvar workbench-cc--data nil)\n")
            duplicate = subprocess.run([sys.executable, "-I", HERE / "map.py", "out"],
                                       cwd=tree, capture_output=True, text=True)
            self.assertNotEqual(0, duplicate.returncode)
            self.assertIn("Multiple state owners for workbench-cc--data", duplicate.stderr)


if __name__ == "__main__":
    unittest.main()
