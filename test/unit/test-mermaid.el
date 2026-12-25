;;; test/unit/test-mermaid.el --- Unit tests for tools/mermaid.el -*- lexical-binding: t; -*-

(require 'test-helper)

;;; ── Stubs ──────────────────────────────────────────────────────────────────

;; The test helper runs deferred configuration eagerly. Scope the Babel
;; stub to this load so it cannot replace Org in other tests.
(defvar org-babel-load-languages)
(defvar workbench-test--babel-languages nil)
(defvar org-babel-default-header-args:mermaid '((:results . "file") (:exports . "results")))
(defvar workbench-test--babel-load-called nil)
(cl-letf ((org-babel-load-languages '((emacs-lisp . t)))
          ((symbol-function 'org-babel-do-load-languages)
           (lambda (_sym langs)
             (setq workbench-test--babel-languages langs
                   workbench-test--babel-load-called t))))
  (workbench-test-load-module "modules/tools/mermaid"))

;;; ── ob-mermaid Tests ───────────────────────────────────────────────────────

(ert-deftest mermaid/babel-mermaid-language-registered ()
  "Mermaid should be registered in org-babel-load-languages."
  (should (assoc 'mermaid workbench-test--babel-languages)))

(ert-deftest mermaid/babel-mermaid-language-enabled ()
  "Mermaid language entry should be enabled (t)."
  (should (eq t (cdr (assoc 'mermaid workbench-test--babel-languages)))))

(ert-deftest mermaid/babel-load-languages-called ()
  "org-babel-do-load-languages should be called to register mermaid."
  (should workbench-test--babel-load-called))

(ert-deftest mermaid/babel-existing-languages-preserved ()
  "Existing babel languages should not be removed when mermaid is added."
  (should (assoc 'emacs-lisp workbench-test--babel-languages)))

(ert-deftest mermaid/ob-mermaid-cli-path-set ()
  "ob-mermaid-cli-path should be set (either found or fallback to \"mmdc\")."
  (should (stringp ob-mermaid-cli-path))
  (should (not (string-empty-p ob-mermaid-cli-path))))

(ert-deftest mermaid/ob-mermaid-cli-path-is-mmdc ()
  "ob-mermaid-cli-path should end with 'mmdc' regardless of full path."
  (should (string-suffix-p "mmdc" ob-mermaid-cli-path)))

(ert-deftest mermaid/named-block-gets-a-real-png-file-parameter ()
  (require 'ob-core)
  (let ((args (copy-tree org-babel-default-header-args:mermaid)))
    (should (equal (alist-get :file (org-babel-generate-file-param "flow" args)) "flow.png"))
    (should (equal (alist-get :results args) "file"))
    (should (equal (alist-get :exports args) "results"))))

(ert-deftest mermaid/explicit-output-path-has-precedence ()
  (require 'ob-core)
  (let ((args (cons '(:file . "overview.svg") (copy-tree org-babel-default-header-args:mermaid))))
    (should (equal (alist-get :file (org-babel-generate-file-param "flow" args)) "overview.svg"))))

;;; ── mermaid-mode Tests ─────────────────────────────────────────────────────

(ert-deftest mermaid/mode-mmdc-location-set ()
  "mermaid-mmdc-location should be set."
  (should (stringp mermaid-mmdc-location))
  (should (not (string-empty-p mermaid-mmdc-location))))

(ert-deftest mermaid/mode-mmdc-location-is-mmdc ()
  "mermaid-mmdc-location should point to mmdc."
  (should (string-suffix-p "mmdc" mermaid-mmdc-location)))

(ert-deftest mermaid/mode-output-format ()
  "mermaid-mode output format should be .png."
  (should (equal mermaid-output-format ".png")))

;;; ── Feature Provide ────────────────────────────────────────────────────────

(ert-deftest mermaid/provides-feature ()
  "Module should provide workbench-mermaid feature."
  (should (featurep 'workbench-mermaid)))

;;; test-mermaid.el ends here
