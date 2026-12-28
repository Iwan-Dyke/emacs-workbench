;;; test/unit/test-keybindings.el --- Tests for system/keybindings.el -*- lexical-binding: t; -*-

;; In batch, Doom's `map!' is stubbed to a no-op (see test-helper.el), so the
;; actual keymap entries created by `map!' cannot be asserted here — those are
;; covered by the behaviour suite against a live daemon. In batch we check
;; the initial state and buffer-local bindings requested from Evil.

(require 'ert)
(require 'cl-lib)
(require 'test-helper)

;; keybindings.el references a large evil/Doom keymap surface via `define-key'
;; and `general-define-key'. In batch none of that is loaded, so stub the
;; state-map variables and general macro as inert targets.
(dolist (map-sym '(evil-normal-state-map evil-visual-state-map
                   evil-motion-state-map evil-emacs-state-map
                   vterm-mode-map treemacs-mode-map org-agenda-mode-map
                   doom-leader-map))
  (unless (boundp map-sym)
    (set map-sym (make-sparse-keymap))))

(unless (fboundp 'general-define-key)
  (defun general-define-key (&rest _) nil))
(unless (fboundp 'evil-window-down) (defun evil-window-down () (interactive)))
(unless (fboundp 'evil-window-up) (defun evil-window-up () (interactive)))
(defvar vterm-keymap-exceptions nil)
(defvar workbench-ai-terminal-hook nil)

(ert-deftest keybindings/view-map-supports-late-evil-and-local-overrides ()
  (workbench-test-fresh-emacs
   '(let ((map (make-sparse-keymap)) (normal (make-sparse-keymap)) initial)
      (cl-letf (((symbol-function 'evil-set-initial-state)
                 (lambda (mode state) (setq initial (list mode state))))
                ((symbol-function 'evil-define-key*)
                 (lambda (state target &rest pairs)
                   (should (eq target map))
                   (should (eq state 'normal))
                   (while pairs (define-key normal (pop pairs) (pop pairs))))))
        (workbench-view-bind-keys map '((("TAB" [tab]) forward-button)
                                        ("C-c v" ignore) ("C-c v" recenter)) 'fixture-mode)
        (should (eq (lookup-key map [tab]) 'forward-button))
        (should-not initial)
        (provide 'evil)
        (should (equal initial '(fixture-mode normal)))
        (workbench-view-bind-keys map '(([remap forward-button] next-line)))
        (should (eq (lookup-key normal (kbd "C-c v")) 'recenter))
        (should (eq (lookup-key normal [remap forward-button]) 'next-line))
        (should (equal map normal))))))

(ert-deftest workflow-bug/14-vterm-exceptions-include-window-nav-keys ()
  "Keep navigation and popup keys in Emacs while preserving user exceptions."
  (let ((vterm-keymap-exceptions '("C-c" "C-h"))
        (cancel (lookup-key global-map (kbd "C-g"))))
    (workbench-test-load-module "modules/system/keybindings.el")
    (dolist (key '("C-c" "C-t" "C-h" "C-j" "C-k" "C-l" "C-S-g"))
      (should (= 1 (cl-count key vterm-keymap-exceptions :test #'equal))))
    (should (eq (lookup-key global-map (kbd "C-S-g")) #'workbench/toggle-chiasmus))
    (should (eq (lookup-key global-map (kbd "C-g")) cancel))))

;;; ── vterm initial evil state ────────────────────────────────────────────────

(ert-deftest keybindings/vterm-starts-in-insert-state ()
  "Loading keybindings.el sets vterm-mode's initial evil state to insert."
  (let ((workbench-ai-terminal-hook nil)
        (calls '()))
    (cl-letf (((symbol-function 'evil-set-initial-state)
               (lambda (mode state) (push (cons mode state) calls))))
      (workbench-test-load-module "modules/system/keybindings.el")
      (should (equal (cdr (assq 'vterm-mode calls)) 'insert)))))

(ert-deftest keybindings/ai-scroll-and-escape-use-separate-evil-states ()
  "The transcript shortcut is specific to Codex."
  (let ((workbench-ai-terminal-hook nil)
        bindings)
    (workbench-test-load-module "modules/system/keybindings.el")
    (cl-letf (((symbol-function 'evil-local-set-key)
               (lambda (state key command)
                 (push (list state key command) bindings))))
      (with-temp-buffer
        (setq-local workbench-ai-terminal-tool "claude")
        (run-hooks 'workbench-ai-terminal-hook))
      (should (equal bindings
                     (list (list 'normal (kbd "C-u") 'workbench/ai-scroll-up)
                           '(insert [M-escape] vterm-send-escape))))
      (setq bindings nil)
      (with-temp-buffer
        (setq-local workbench-ai-terminal-tool "codex")
        (run-hooks 'workbench-ai-terminal-hook))
      (should (member (list 'insert (kbd "C-c t") 'workbench/ai-codex-transcript)
                      bindings)))))

(ert-deftest keybindings/insert-keeps-user-bindings-and-moves-only-stock-completions ()
  (workbench-test-load-module "modules/system/keybindings.el")
  (let ((map (make-sparse-keymap)))
    (define-key map (kbd "C-t") #'ignore)
    (define-key map (kbd "C-x C-s") #'ignore)
    (define-key map (kbd "C-x C-f") 'company-files)
    (define-key map (kbd "C-x F") #'ignore)
    (workbench--align-insert-keys map)
    (should (eq (lookup-key map (kbd "C-t")) #'ignore))
    (should (eq (lookup-key map (kbd "C-x C-s")) #'ignore))
    (should (eq (lookup-key map (kbd "C-x F")) #'ignore))
    (should (eq (lookup-key map (kbd "C-x C-f")) 'company-files))
    (define-key map (kbd "C-x F") nil)
    (dotimes (_ 2) (workbench--align-insert-keys map))
    (should-not (lookup-key map (kbd "C-x C-f")))
    (should (eq (lookup-key map (kbd "C-x F")) 'company-files))))

(defvar workbench/profile)
(defvar workbench/default-ai-tool)
(defvar workbench-short-key-menus)

(ert-deftest keybindings/short-submenus-keep-overrides-and-support-hint-titles ()
  (workbench-test-load-module "modules/system/keybindings.el")
  (let ((workbench-short-key-menus t))
    (dolist (pair '(("SPC p" . "") ("M-SPC p" . "group:project")))
      (should (equal "Projects" (cdr (workbench--key-hint pair)))))
    (should (equal "Local custom action" (cdr (workbench--key-hint '("SPC e" . "Local custom action")))))
    (should (equal "Explain a key" (cdr (workbench--key-hint '("SPC h k" . "helpful-key")))))
    (should (equal "This mode" (cdr (workbench--key-hint '("M-SPC h b m" . "which-key-show-major-mode")))))
    (should-not (workbench--key-hint '("SPC f u" . "Sudo find file")))
    (should-not (workbench--key-hint '("M-SPC p k" . "Kill project buffers")))
    (should (workbench--key-hint '("SPC p S" . "Save project files")))
    (setq workbench-short-key-menus nil)
    (should (equal (workbench--key-hint '("SPC f u" . "Sudo find file"))
                   '("SPC f u" . "Sudo find file")))))

(ert-deftest keybindings/stock-indentation-stays-accessible-and-custom-keys-win ()
  (workbench-test-load-module "modules/system/keybindings.el")
  (dolist (command '(evil-shift-right-line org-metaright evil-markdown-shift-right-line))
    (let ((map (make-sparse-keymap)))
      (define-key map (kbd "C-t") command)
      (dotimes (_ 2) (workbench--align-insert-keys map))
      (should (eq (lookup-key map (kbd "C-x T")) command))
      (should (eq (lookup-key map (kbd "C-t")) #'workbench/toggle-popup-terminal))))
  (let ((map (make-sparse-keymap)))
    (define-key map (kbd "C-t") 'org-metaright)
    (define-key map (kbd "C-x T") #'ignore)
    (workbench--align-insert-keys map)
    (should (eq (lookup-key map (kbd "C-x T")) #'ignore))
    (should (eq (lookup-key map (kbd "C-t")) 'org-metaright))))

(ert-deftest keybindings/menus-show-the-profile-and-can-be-expanded-without-rebinding ()
  (workbench-test-load-module "modules/system/keybindings.el")
  (let ((workbench/profile "work")
        (workbench/default-ai-tool "kiro")
        (workbench-short-key-menus t)
        (old (lookup-key ctl-x-map "r")))
    (should (equal (workbench--key-hint '("SPC a p" . "Toggle default AI pane"))
                   '("SPC a p" . "Default pane · Kiro")))
    (should (equal (workbench--key-hint '("M-SPC a a" . "Open AI workspace"))
                   '("M-SPC a a" . "Workspace · Kiro")))
    (should (equal (workbench--key-hint '("C-x C-s" . "workbench-knot-save"))
                   '("C-x C-s" . "Save KNOT note")))
    (should-not (workbench--key-hint '("C-x C-s" . "different-command")))
    (should-not (workbench--key-hint '("SPC w u" . "Resume personal projects")))
    (should-not (workbench--key-hint '("C-x r" . "prefix")))
    (workbench/toggle-key-menus)
    (should (equal (workbench--key-hint '("C-x r" . "prefix")) '("C-x r" . "prefix")))
    (should (eq (lookup-key ctl-x-map "r") old))
    (workbench/toggle-key-menus)
    (setq workbench/profile "personal" workbench/default-ai-tool "codex")
    (should (workbench--key-hint '("SPC w u" . "Resume personal projects")))
    (should (equal (cdr (workbench--key-hint '("SPC a p" . "Toggle default AI pane")))
                   "Default pane · Codex"))))

(ert-deftest keybindings/cancel-leaves-escape-prefix-and-local-shortcuts-intact ()
  (workbench-test-load-module "modules/system/keybindings.el")
  (let ((map (make-sparse-keymap)))
    (define-key map (kbd "C-g") #'ignore)
    (define-key map (kbd "ESC ESC") #'repeat-complex-command)
    (dotimes (_ 2) (workbench--prefix-cancel map))
    (should (eq (lookup-key map (kbd "C-g")) #'ignore))
    (should (eq (lookup-key map [escape]) #'keyboard-quit))
    (should (eq (lookup-key map (kbd "ESC ESC")) #'repeat-complex-command))))

(provide 'test-keybindings)
;;; test-keybindings.el ends here
