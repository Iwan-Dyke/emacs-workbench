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

(provide 'test-keybindings)
;;; test-keybindings.el ends here
