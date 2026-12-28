;;; theme-steps.el --- Check resolved Doom faces in a real frame -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'ert)

(defun wb-theme-luminance (colour)
  "WCAG relative luminance of a face colour or an opaque Canvas pixel."
  (when (integerp colour)
    (setq colour (format "#%06x" (logand #xffffff colour))))
  (cl-loop for channel in (color-values colour)
           for weight in '(0.2126 0.7152 0.0722)
           for x = (/ channel 65535.0)
           sum (* weight (if (<= x 0.04045) (/ x 12.92)
                           (expt (/ (+ x 0.055) 1.055) 2.4)))))

(defun wb-theme-readable (role ink fill &optional minimum)
  (let* ((a (wb-theme-luminance ink)) (b (wb-theme-luminance fill))
         (ratio (/ (+ 0.05 (max a b)) (+ 0.05 (min a b)))))
    (when (< ratio (or minimum 4.5))
      (error "%s %s contrast %.2f for %s on %s" workbench/default-theme role ratio ink fill))))

(defun wb-theme-check-panels ()
  (let ((palette (workbench-canvas-palette))
        (focused (workbench-cc-canvas--colour :focused)))
    (should-not (= (plist-get palette :active) (plist-get palette :bad)))
    (dolist (role '(:fg :muted :accent :active :good :warn :bad))
      (wb-theme-readable role (plist-get palette role) (plist-get palette :focus)))
    (dolist (role '(:decoration :dim))
      (let ((ink (workbench-cc-canvas--colour role)))
        (wb-theme-readable role ink (workbench-canvas-mix focused ink 0.15))))))

(defun wb-theme-check-professional ()
  ;; Force deferred package faces to load after switching to a light background.
  (require 'magit-diff)
  (require 'diff-mode)
  (require 'dired)
  (require 'org-agenda)
  (require 'vterm)
  (should (equal (face-background 'magit-diff-added-highlight) (face-background 'region)))
  (should-not (equal (face-background 'magit-diff-removed-highlight) (face-background 'region)))
  (dolist (face '(default warning error diff-error dired-broken-symlink
                  magit-diff-hunk-heading magit-diff-lines-heading magit-diff-whitespace-warning
                  magit-diff-added-highlight magit-diff-removed-highlight
                  org-level-6 org-level-7 org-level-8 org-agenda-date-today org-date-selected
                  org-upcoming-distant-deadline org-mode-line-clock-overrun doom-modeline-debug-visual
                  vertico-current help-key-binding isearch isearch-group-1 isearch-group-2))
    (wb-theme-readable face (face-foreground face nil t)
                       (or (face-background face nil t) (face-background 'default))))
  (dolist (face '(vterm-color-black vterm-color-bright-black))
    (wb-theme-readable face (face-foreground face nil t) (face-background 'default))))

(defun wb-theme-select (theme)
  (cl-letf (((symbol-function 'completing-read) (lambda (&rest _) (workbench--theme-label theme))))
    (workbench/switch-theme)))

(defun wb-theme-check-contrast ()
  (with-selected-frame (seq-find #'display-graphic-p (frame-list))
    (let ((original workbench/default-theme))
      (unwind-protect
          (dolist (theme workbench/themes)
            (wb-theme-select theme)
            (let ((background (face-background 'default))
                  (fill (face-background 'workbench-selected-row nil t)))
              (wb-theme-readable 'selection fill background 3)
              (wb-theme-readable 'workbench-selected-row (face-foreground 'workbench-selected-row nil t) fill)
              (dolist (face '(shadow font-lock-comment-face line-number))
                (wb-theme-readable face (face-foreground face nil t) background)))
            (when (face-background 'workbench-canvas-panel)
              (wb-theme-check-panels))
            (pcase theme
              ('workbench-matrix
               (wb-theme-readable :dim (workbench-cc-canvas--colour :dim)
                                  (workbench-cc-canvas--colour :focused)))
              ('workbench-professional (wb-theme-check-professional))))
        (wb-theme-select original))))
  t)

;;; theme-steps.el ends here
