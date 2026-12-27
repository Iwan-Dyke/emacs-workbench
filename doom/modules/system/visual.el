;;; system/visual.el -*- lexical-binding: t; -*-

;; Visual enhancements for workbench buffers:
;;   - lin: subtle hl-line styling for selection-oriented buffers
;;   - org-modern: clean org headings, tags, timestamps in agenda
;;   - hl-line: enabled in custom dashboard/list modes

(defvar dimmer-fraction)
(defvar org-agenda-block-separator)
(defvar org-agenda-time-grid)
(defvar org-modern-block-fringe)
(defvar org-modern-checkbox)
(defvar org-modern-keyword)
(defvar org-modern-list)
(defvar org-modern-priority)
(defvar org-modern-progress)
(defvar org-modern-replace-stars)
(defvar org-modern-star)
(defvar org-modern-table)
(defvar org-modern-tag)
(defvar org-modern-timestamp)
(defvar pulsar-delay)
(defvar pulsar-face)
(defvar pulsar-iterations)
(defvar zone-programs)
(defvar workbench/profile)  ; defined in system/core.el

;;; ── Lin (enhanced hl-line for list buffers) ────────────────────────────────

(declare-function lin-mode "ext:lin")
;; Configure these modes directly. Setting lin-mode-hooks alone only
;; registers them when lin-global-mode is enabled.
(dolist (hook '(workbench-repos-mode-hook workbench-slide-library-mode-hook workbench-cc-mode-hook
                org-agenda-mode-hook dired-mode-hook))
  (add-hook hook #'lin-mode))

;; Enable hl-line in project dashboard (not a lin candidate since it's
;; not strictly line-selection, but the highlight helps readability)
(defun workbench--maybe-enable-hl-line ()
  "Enable hl-line in workbench special-mode buffers."
  (when (string-prefix-p "*workbench:" (buffer-name))
    (hl-line-mode 1)))

(add-hook 'special-mode-hook #'workbench--maybe-enable-hl-line)

;;; ── Org-modern (clean org visuals) ─────────────────────────────────────────

(after! org
  (when (fboundp 'global-org-modern-mode)
    (setq org-modern-star 'replace
          org-modern-replace-stars "◉○◈◇▸"
          org-modern-table nil            ; keep org tables as-is
          org-modern-list '((?- . "•")
                            (?+ . "◦"))
          org-modern-checkbox '((?X . "☑")
                                (?- . "◧")
                                (?\s . "☐"))
          org-modern-tag t
          org-modern-timestamp t
          org-modern-priority t
          org-modern-progress 12
          org-modern-keyword t
          org-modern-block-fringe t)
    (global-org-modern-mode 1)))

;;; ── Agenda visual tweaks ───────────────────────────────────────────────────

(after! org-agenda
  ;; Lin handles hl-line in agenda. Add visual breathing room.
  (setq org-agenda-block-separator ?─
        org-agenda-time-grid '((daily today require-timed)
                               (800 1000 1200 1400 1600 1800 2000)
                               " ┄┄┄┄┄ " "┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄")))

;;; ── Pulsar (phosphor persistence — flash line on jump) ──────────────────────

(after! pulsar
  (when (fboundp 'pulsar-global-mode)
    (setq pulsar-face 'pulsar-green
          pulsar-delay 0.04
          pulsar-iterations 8)
    (pulsar-global-mode 1)))

;;; ── Dimmer (phosphor decay — fade inactive windows) ────────────────────────

(defvar dimmer-buffer-exclusion-regexps)

(after! dimmer
  (when (fboundp 'dimmer-mode)
    (setq dimmer-fraction 0.4)
    ;; Preserve the package's echo area exclusions and user additions.
    (dolist (pattern '("\\*Minibuf" "\\*which-key" "\\*Messages" "\\*vterm" "\\*Treemacs"))
      (add-to-list 'dimmer-buffer-exclusion-regexps pattern))
    (when (fboundp 'dimmer-configure-magit)
      (dimmer-configure-magit))
    (dimmer-mode 1)))

;;; ── Matrix-specific visual enhancements ────────────────────────────────────

(defun workbench--matrix-theme-active-p ()
  "Return non-nil when graphical Matrix supplies extra line spacing."
  (memq 'workbench-matrix custom-enabled-themes))

(defvar workbench--previous-line-spacing :inactive
  "Default spacing before Matrix was enabled, or :inactive.")

(defvar-local workbench--matrix-fixes-spacing nil
  "Non-nil when Matrix supplied a temporary terminal spacing override.")

(defun workbench--sync-terminal-spacing ()
  "Keep the vterm grid aligned, preserving any explicit buffer override."
  (cond
   ((workbench--matrix-theme-active-p)
    (unless (local-variable-p 'line-spacing)
      (setq-local line-spacing nil workbench--matrix-fixes-spacing t)))
   (workbench--matrix-fixes-spacing
    (unless line-spacing (kill-local-variable 'line-spacing))
    (setq workbench--matrix-fixes-spacing nil))))

(defun workbench--sync-theme-spacing (&rest _)
  "Apply Matrix spacing to new and existing buffers, restoring it on exit."
  ;; Both Emacs and Doom announce the same change. Visit shells once.
  (let ((active (and (workbench--matrix-theme-active-p) t))
        (was-active (not (eq workbench--previous-line-spacing :inactive))))
    (unless (eq active was-active)
      (if active
          (progn
            (setq workbench--previous-line-spacing (default-value 'line-spacing))
            (setq-default line-spacing 2))
        (setq-default line-spacing workbench--previous-line-spacing)
        (setq workbench--previous-line-spacing :inactive))
      (dolist (buffer (buffer-list))
        (with-current-buffer buffer
          (when (derived-mode-p 'vterm-mode)
            (workbench--sync-terminal-spacing)))))))

(add-hook 'vterm-mode-hook #'workbench--sync-terminal-spacing)
(dolist (hook '(doom-load-theme-hook enable-theme-functions disable-theme-functions))
  (add-hook hook #'workbench--sync-theme-spacing))

;;; ── Zone-matrix screensaver ────────────────────────────────────────────────

(defvar workbench/enable-screensaver t
  "When non-nil, zone-matrix screensaver activates after idle timeout.")

(defun workbench/toggle-screensaver ()
  "Toggle the zone-matrix screensaver on or off."
  (interactive)
  (setq workbench/enable-screensaver (not workbench/enable-screensaver))
  (if workbench/enable-screensaver
      (progn
        (when (fboundp 'zone-when-idle)
          (zone-when-idle 300))
        (message "Screensaver enabled"))
    (when (fboundp 'zone-leave-me-alone)
      (zone-leave-me-alone))
    (message "Screensaver disabled")))

(after! zone
  (when (and (require 'zone-matrix nil t)
             (string= workbench/profile "personal"))
    (setq zone-programs [zone-matrix])
    (when (and workbench/enable-screensaver
               (fboundp 'zone-when-idle))
      (zone-when-idle 300))))

;;; visual.el ends here
