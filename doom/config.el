;;; config.el -*- lexical-binding: t; -*-

;; ── Module Load Order ─────────────────────────────────────────────────────────
;;
;; Modules are loaded in dependency order. Rules:
;;   1. system/core MUST load first (provides profile, defvars)
;;   2. tools/shell MUST precede tools/jira and workflows/* (shell helpers)
;;   3. tools/popup MUST precede tools/git and tools/terminals (popup infra)
;;   4. tools/async-eval MUST precede tools/jira and workflows/command-centre
;;   5. tools/files MUST precede workflows/* (project-root, treemacs)
;;   6. tools/jira MUST precede workflows/org and workflows/command-centre
;;   7. workflows/coding MUST precede workflows/session (workspace ops)
;;   8. tools/terminals → workflows/ai → workflows/coding (project AI pane)
;;   9. tools/editor-context → shared project context → AI, Trace, project links
;;  10. workflows/repos supplies Git data to both dashboards
;;  11. system/keybindings MUST load last (references all other modules)
;;
;; Do NOT reorder without checking these constraints.

(load! "modules/system/core")
(load! "modules/system/workspace-registry")
(workbench--load-profile-settings)
(load! "modules/system/interface")
(load! "modules/system/visual")
(load! "modules/tools/shell")
(load! "modules/tools/display")
(load! "modules/tools/canvas-draw")
(load! "modules/tools/canvas-ui")
(load! "modules/tools/popup")
(load! "modules/tools/async-eval")
(load! "modules/tools/files")
(load! "modules/tools/editor-context")
(load! "modules/tools/web")
(load! "modules/tools/git")
(load! "modules/tools/terminals")
(load! "modules/tools/languages")
(load! "modules/tools/mermaid")
(load! "modules/tools/formatting")
(load! "modules/tools/jira")
(load! "modules/workflows/ai")
(load! "modules/workflows/coding")
(load! "modules/workflows/ai-context")
(load! "modules/workflows/trace")
(autoload 'workbench/toggle-chiasmus (expand-file-name "modules/workflows/chiasmus" doom-user-dir)
  "Toggle the local Chiasmus code graph." t)
(load! "modules/workflows/dashboard-canvas")
(load! "modules/workflows/web-workspace")
(setq workbench-web-display-function #'workbench-web-display-in-workspace)
(load! "modules/workflows/repos")
(load! "modules/workflows/project-dashboard")
(load! "modules/workflows/org")
(load! "modules/workflows/slides")
(load! "modules/workflows/knot")
(load! "modules/workflows/project-links")
(load! "modules/workflows/session")
(load! "modules/workflows/command-centre")
(load! "modules/workflows/home")
(load! "modules/system/action-search")
(load! "modules/system/keybindings")
