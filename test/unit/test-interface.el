;;; test/unit/test-interface.el --- Tests for interface module -*- lexical-binding: t; -*-

(require 'ert)
(require 'cl-lib)
(require 'test-helper)

(workbench-test-load-module "modules/system/interface.el")

(ert-deftest interface/close-pane-stops-at-the-last-window ()
  (save-window-excursion
    (delete-other-windows)
    (let ((original (selected-window)))
      (select-window (split-window-below))
      (workbench/close-pane)
      (should (eq (selected-window) original))
      (should-error (workbench/close-pane) :type 'user-error)
      (should (window-live-p original)))))

;;; ── Resize mode ────────────────────────────────────────────────────────────

(ert-deftest interface/resize-exit-clears-map ()
  "Exiting resize mode restores the previously active keymap."
  (let* ((prior-map (make-sparse-keymap))
         (exit-prior (set-transient-map prior-map t)))
    (unwind-protect
        (progn
          (workbench/resize-mode)
          (should (eq (key-binding "h") #'workbench/resize-left))
          (workbench--resize-exit)
          (should (eq (cadr overriding-terminal-local-map) prior-map)))
      (workbench--resize-exit)
      (funcall exit-prior))))

(ert-deftest interface/resize-map-has-h-l-j-k ()
  "Resize map binds h, l, j, k."
  (should (eq (lookup-key workbench-resize-map "h") #'workbench/resize-left))
  (should (eq (lookup-key workbench-resize-map "l") #'workbench/resize-right))
  (should (eq (lookup-key workbench-resize-map "j") #'workbench/resize-down))
  (should (eq (lookup-key workbench-resize-map "k") #'workbench/resize-up)))

(ert-deftest interface/resize-map-has-default-exit ()
  "Resize map has C-g and escape bindings for explicit exit."
  (should (eq (lookup-key workbench-resize-map (kbd "C-g")) #'workbench--resize-exit))
  (should (eq (lookup-key workbench-resize-map [escape]) #'workbench--resize-exit)))

(ert-deftest interface/resize-map-has-balance ()
  "Resize map has = for balance-windows."
  (should (lookup-key workbench-resize-map "=")))

;;; ── Window navigation ──────────────────────────────────────────────────────

(ert-deftest interface/window-left-is-interactive ()
  "workbench/window-left is an interactive command."
  (should (commandp #'workbench/window-left)))

(ert-deftest interface/window-right-is-interactive ()
  "workbench/window-right is an interactive command."
  (should (commandp #'workbench/window-right)))

(ert-deftest interface/resize-mode-is-interactive ()
  "workbench/resize-mode is an interactive command."
  (should (commandp #'workbench/resize-mode)))

;;; ── Theme switching ────────────────────────────────────────────────────────

(defvar +workspaces-main)

(ert-deftest interface/both-profiles-start-with-graphical-matrix ()
  (dolist (profile '("personal" "work"))
    (let ((workbench/profile profile) +workspaces-main workbench/default-ai-tool
          workbench/command-centre-view workbench/default-theme loaded)
      (workbench--load-profile-file (concat profile ".el"))
      (cl-letf (((symbol-function 'workbench--load-theme)
                 (lambda (theme) (setq loaded theme))))
        (workbench--apply-default-theme)
        (should (eq loaded 'workbench-matrix))
        (setq workbench/default-theme 'local-favourite)
        (workbench--apply-default-theme)
        (should (eq loaded 'local-favourite))))))

(ert-deftest interface/themes-list-defined ()
  "workbench/themes contains available themes."
  (should (listp workbench/themes))
  (should (memq 'workbench-professional workbench/themes))
  (should (memq 'workbench-wayne-tech workbench/themes))
  (should (memq 'workbench-imperial workbench/themes))
  (should (memq 'workbench-tardis workbench/themes))
  (should (memq 'workbench-matrix workbench/themes))
  (should (memq 'workbench-matrix-terminal workbench/themes)))

(ert-deftest interface/picker-distinguishes-both-variants-and-keeps-local-additions ()
  (let ((workbench/themes (append workbench/themes '(local-favourite)))
        (workbench/default-theme nil)
        selected)
    (dolist (pair '(("Matrix / Terminal" . workbench-matrix-terminal)
                    ("Matrix / Graphical" . workbench-matrix)
                    ("Professional" . workbench-professional)
                    ("Wayne Tech" . workbench-wayne-tech)
                    ("Imperial" . workbench-imperial)
                    ("TARDIS OS / Twelve" . workbench-tardis)
                    ("local-favourite" . local-favourite)))
      (cl-letf (((symbol-function 'completing-read)
                 (lambda (_ choices &rest _)
                   (should (equal (assoc (car pair) choices) pair))
                   (car pair)))
                ((symbol-function 'workbench--load-theme) (lambda (theme) (setq selected theme))))
        (call-interactively #'workbench/switch-theme)
        (should (eq selected (cdr pair)))
        (should (eq selected workbench/default-theme))))))

(ert-deftest interface/failed-theme-switch-restores-the-original-stack ()
  (let ((custom-enabled-themes '(contrast original))
        (workbench/themes '(broken))
        (workbench/default-theme 'original))
    (cl-letf (((symbol-function 'completing-read) (lambda (&rest _) "broken"))
              ((symbol-function 'disable-theme)
               (lambda (theme) (setq custom-enabled-themes (remq theme custom-enabled-themes))))
              ((symbol-function 'enable-theme) (lambda (theme) (push theme custom-enabled-themes)))
              ((symbol-function 'load-theme)
               (lambda (theme &rest _)
                 (push theme custom-enabled-themes)
                 (error "Theme failed partway through loading"))))
      (should-error (workbench/switch-theme))
      (should (equal custom-enabled-themes '(contrast original)))
      (should (eq workbench/default-theme 'original)))))

(ert-deftest interface/switch-theme-is-interactive ()
  "workbench/switch-theme is an interactive command."
  (should (commandp #'workbench/switch-theme)))

(provide 'test-interface)
;;; test-interface.el ends here
