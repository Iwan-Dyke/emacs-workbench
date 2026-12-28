;;; delivery-input.el --- PACE keyboard, pointer and viewport commands -*- lexical-binding: t; -*-

;; The controller installs these maps after its commands and the reference
;; board are loaded. Navigation state belongs to delivery-selection.
(require 'cl-lib)
(require 'seq)
(require 'workbench-display
         (expand-file-name "../tools/display" (file-name-directory (macroexp-file-name))))
(require 'workbench-delivery-selection
         (expand-file-name "delivery-selection" (file-name-directory (macroexp-file-name))))
(autoload 'mwheel-scroll "mwheel" nil t)
(defvar workbench-cc-mode-map)
(declare-function workbench-cc-canvas--inside-p "command-centre-canvas-model")
(declare-function workbench-cc-canvas--step-zoom "command-centre-canvas-model")
(declare-function workbench-cc-canvas--show-zoom "command-centre-surface")
(declare-function workbench-cc-canvas--pinch "command-centre-surface")
(declare-function workbench-delivery--repaint-ticket "delivery-canvas")
(declare-function workbench-delivery--highlight "delivery-text")
(declare-function workbench-delivery--move "delivery")
(declare-function workbench-delivery--toggle-row "delivery")
(declare-function workbench-delivery--goto "delivery")
(declare-function workbench-delivery-inspect "delivery")
(declare-function workbench-delivery-signals "delivery")
(declare-function workbench-delivery-render "delivery")
(declare-function workbench-delivery--up-level "delivery")
(declare-function workbench-delivery-expand "delivery")
(declare-function workbench-delivery-back "delivery")
(declare-function workbench-delivery--open-detail "delivery")
(declare-function workbench-delivery-workflow "delivery")
(declare-function workbench-delivery-people "delivery-people")
(declare-function workbench-delivery-move "delivery-people")
(declare-function workbench-delivery--confirm-allocation "delivery-people")
(declare-function workbench-delivery--people-page "delivery-people")
(declare-function workbench-delivery-create "delivery-actions")
(declare-function workbench-delivery--request-detail "delivery")
(declare-function workbench-cc-refresh "command-centre")

(defun workbench-delivery-assignments ()
  "Toggle the selected workflow's Jira assignment tree."
  (interactive)
  (if (eq workbench-delivery--page 'overview)
      (progn (setq workbench-delivery--expanded (not workbench-delivery--expanded))
             (workbench-delivery-render))
    (workbench-delivery-people)))

(defun workbench-delivery-left ()
  "Go up a level or fold a workflow."
  (interactive)
  (cond ((workbench-delivery--inside-p) (workbench-delivery--up-level))
        ((and (eq workbench-delivery--page 'overview)
              (member workbench-delivery--selected workbench-delivery--open-flows))
         (workbench-delivery-expand))
        ((and (eq workbench-delivery--page 'overview) workbench-delivery--expanded)
         (workbench-delivery-assignments))
        ((not (eq workbench-delivery--page 'overview)) (workbench-delivery-back))))

(defun workbench-delivery-right ()
  "Enter the inline ticket list or open the selected ticket's evidence."
  (interactive)
  (workbench-delivery-enter))

(defun workbench-delivery-enter ()
  "Inspect the selected ticket, confirm a local choice or open a member picker."
  (interactive)
  (pcase workbench-delivery--page
    ('overview
     (cond ((not (workbench-delivery--row)) (workbench-delivery-create))
           ((workbench-delivery--inside-p)
            (workbench-delivery--open-detail (cdr workbench-delivery--target)))
           (t (workbench-delivery-workflow))))
    ((or 'people 'directory) (workbench-delivery-move))
    ('allocate (workbench-delivery--confirm-allocation))
    ((or 'source 'detail 'board) (workbench-delivery-inspect))
    (_ (when-let* ((key (workbench-delivery--key)))
         (workbench-delivery--open-detail key)))))

(defun workbench-delivery-refresh ()
  "Retry the current Jira read, or refresh the shared dashboard."
  (interactive)
  (pcase workbench-delivery--page
    ('directory (workbench-delivery--people-page 0))
    ('source (workbench-delivery--request-detail t) (workbench-delivery-render))
    (_ (workbench-cc-refresh))))

(defun workbench-delivery-previous-people ()
  "Browse the previous range of Jira accounts." (interactive)
  (workbench-delivery--people-page -1))
(defun workbench-delivery-next-people ()
  "Browse the next range of Jira accounts." (interactive)
  (workbench-delivery--people-page 1))
(defun workbench-delivery--current-zoom ()
  (plist-get workbench-delivery--canvas :zoom))

(defun workbench-delivery--set-zoom (zoom)
  (setq workbench-delivery--zoom zoom)
  (workbench-delivery-render))

(defun workbench-delivery--zoom (step)
  "Adjust Canvas size by STEP presets, or text size in a native page."
  (if workbench-delivery--canvas
      (progn
        (workbench-delivery--set-zoom
         (workbench-cc-canvas--step-zoom (workbench-delivery--current-zoom) step))
        (workbench-cc-canvas--show-zoom
         "Workflow cards" (workbench-delivery--current-zoom) workbench-delivery--zoom))
    (if (zerop step) (text-scale-set 0) (text-scale-increase step))))

(defun workbench-delivery-zoom-in () "Increase card or text size." (interactive)
  (workbench-delivery--zoom 1))
(defun workbench-delivery-zoom-out () "Decrease card or text size." (interactive)
  (workbench-delivery--zoom -1))
(defun workbench-delivery-fit () "Restore automatic sizing." (interactive)
  (workbench-delivery--zoom 0))

(defun workbench-delivery-pinch (event)
  "Handle trackpad EVENT at a bounded size."
  (interactive "e")
  (workbench-cc-canvas--pinch event #'workbench-delivery--current-zoom #'workbench-delivery--set-zoom))

(defun workbench-delivery--scroll-report (step)
  "Scroll STEP rows through the open report without wrapping at the ends."
  (let* ((targets (workbench-delivery--report-targets))
         (current (workbench-delivery--selection))
         (pos (or (cl-position current targets :test #'equal) 0))
         (next (nth (max 0 (min (1- (length targets)) (+ pos step))) targets)))
    (when (and next (not (equal current next)))
      (workbench-delivery--select next)
      (unless (and (consp next) (equal (car-safe current) (car next))
                   (workbench-delivery--repaint-ticket))
        (workbench-delivery-render)))))

(defun workbench-delivery--scroll-page (direction)
  "Move through one screen in DIRECTION in the report or the native buffer."
  (cond
   ((eq (plist-get workbench-delivery--canvas :mode) 'rows)
    (let ((n (cl-loop for (_ . table) in (plist-get workbench-delivery--canvas :tables)
                      sum (1+ (plist-get table :count)))))
      (workbench-delivery--scroll-report (* direction (max 1 (1- n))))))
   (workbench-delivery--canvas (workbench-delivery--move direction))
   ((> direction 0) (scroll-up-command))
   (t (scroll-down-command))))

(defun workbench-delivery-page-down ()
  "Scroll the report or native text down a page."
  (interactive)
  (workbench-delivery--scroll-page 1))

(defun workbench-delivery-page-up ()
  "Scroll the report or native text up a page."
  (interactive)
  (workbench-delivery--scroll-page -1))

(defun workbench-delivery-wheel (event)
  "Scroll the current Canvas level with EVENT. Keep native scrolling in text."
  (interactive "e")
  (let ((window (posn-window (event-start event))))
    (when (window-live-p window)
      (with-selected-window window
        (let ((step (if (memq (event-basic-type event) '(wheel-up mouse-4)) -1 1)))
          (cond ((not workbench-delivery--canvas) (mwheel-scroll event))
                ((eq (plist-get workbench-delivery--canvas :mode) 'rows)
                 (workbench-delivery--scroll-report step))
                (t (workbench-delivery--move step))))))))

(defun workbench-delivery-click (event)
  "Select a text row or activate a Canvas target at mouse EVENT."
  (interactive "e")
  (let* ((pos (event-start event))
         (point (posn-point pos))
         (window (posn-window pos)))
    (when (window-live-p window) (select-window window))
    (let* ((xy (posn-object-x-y pos))
           (zoom (and (integerp point) (get-text-property point 'workbench-cc-zoom-step)))
           (hit (and xy (seq-find (lambda (pair)
                                    (workbench-cc-canvas--inside-p (cdr pair) (car xy) (cdr xy)))
                                  (plist-get workbench-delivery--canvas :hits))))
           (id (and (integerp point) (get-text-property point 'delivery-row))))
      (cond (zoom (workbench-delivery--zoom zoom))
            ((and (integerp point) (get-text-property point 'delivery-link))
             (goto-char point)
             (workbench-delivery-inspect))
            ((eq (car-safe (car hit)) 'fold)
             (workbench-delivery--toggle-row (cdar hit)))
            ((eq (car-safe (car hit)) 'tasks)
             (workbench-delivery--goto 'tasks nil nil (cdar hit)))
            ((eq (car hit) :workflow) (workbench-delivery-workflow))
            ((eq (car hit) :signals) (workbench-delivery-signals))
            ((car hit)
             (if (equal (car hit) (workbench-delivery--selection)) (workbench-delivery-enter)
               (workbench-delivery--select (car hit)) (workbench-delivery-render)))
            (id (workbench-delivery--select id) (workbench-delivery--highlight))
            (t (mouse-set-point event))))))

(defvar workbench-delivery-mode-map (make-sparse-keymap))
(workbench-view-bind-keys
 workbench-delivery-mode-map
 '((("k" "<up>") workbench-delivery-up)
   (("<backtab>" "<S-tab>") workbench-delivery-report)
   ("P" workbench-delivery-assignments)
   (("j" "<down>") workbench-delivery-down)
   ("<next>" workbench-delivery-page-down)
   ("<prior>" workbench-delivery-page-up)
   (("h" "<left>") workbench-delivery-left)
   (("l" "<right>") workbench-delivery-right)
   (("TAB" "<tab>") workbench-delivery-expand)
   ("H" workbench-delivery-toggle-week)
   (("RET" "<return>") workbench-delivery-enter)
   (("i" "I") workbench-delivery-inspect)
   ("C-c e" workbench/feature-links)
   ("e" workbench-delivery-tree)
   ("q" workbench-delivery-back)
   ("o" workbench-delivery-overview)
   ("O" workbench-delivery-workflow)
   ("b" workbench-delivery-board)
   ("N" workbench-delivery-ready)
   ("u" workbench-delivery-backlog)
   (("f" [remap evil-snipe-f]) workbench-delivery-stories)
   ("y" workbench-delivery-yesterday)
   (("t" [remap evil-snipe-t]) workbench-delivery-signals)
   (("T" [remap evil-snipe-T]) workbench-delivery-tasks)
   ("p" workbench-delivery-people)
   ("m" workbench-delivery-move)
   (("s" [remap evil-snipe-s]) workbench-delivery-support)
   ("L" workbench-delivery-lead)
   ("n" workbench-delivery-next)
   (("S" [remap evil-snipe-S]) workbench-delivery-start)
   ("a" workbench-delivery-add)
   ("A" workbench-delivery-add-account)
   ("D" workbench-delivery-forget)
   ("w" workbench-delivery-organise)
   ("W" workbench-delivery-create)
   (("F" [remap evil-snipe-F]) workbench-delivery-feature)
   (("/" "C-s") workbench-delivery-find)
   ("c" workbench-delivery-comments)
   ("M" workbench-delivery-more-comments)
   ("v" workbench-delivery-value)
   ("d" workbench-delivery-source)
   ("J" workbench-delivery-open-jira)
   ("r" workbench-cc-redraw)
   ("R" workbench-delivery-refresh)
   (("-" "s--" "C--" "C-x C--") workbench-delivery-zoom-out)
   (("+" "=" "s-+" "s-=" "C-+" "C-=" "C-x C-+" "C-x C-=") workbench-delivery-zoom-in)
   (("0" "s-0" "C-0" "C-x C-0") workbench-delivery-fit)
   ([pinch] workbench-delivery-pinch)
   ([mouse-1] workbench-delivery-click)
   (([wheel-up] [wheel-down] [mouse-4] [mouse-5]) workbench-delivery-wheel)
   ("?" workbench-delivery-help)))

(defvar workbench-delivery-board-map (make-sparse-keymap))
(set-keymap-parent workbench-delivery-board-map workbench-cc-mode-map)
(workbench-view-bind-keys
 workbench-delivery-board-map
 '((("RET" [return]) workbench-delivery-inspect)
   ("J" workbench-delivery-open-jira)
   (("q" "o" "b") workbench-delivery-overview)))

(defvar workbench-delivery-directory-map (make-sparse-keymap))
(set-keymap-parent workbench-delivery-directory-map workbench-delivery-mode-map)
(workbench-view-bind-keys
 workbench-delivery-directory-map
 '(("C" workbench-delivery-connect)
   ("[" workbench-delivery-previous-people)
   ("]" workbench-delivery-next-people)))

(provide 'workbench-delivery-input)
;;; delivery-input.el ends here
