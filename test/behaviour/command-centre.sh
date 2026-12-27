# shellcheck shell=bash
# Sourced by test/run-behaviour-tests.sh in the disposable test environment.

test_command_centre() {
    info "── Command Centre ──"

    if [[ "$PROFILE" != "work" ]]; then
        info "(skipped — work profile only)"
        return
    fi

    assert_true "command centre buffer exists" \
        '(buffer-live-p (get-buffer "*command-centre*"))'

    assert_equal "command centre is in normal evil state" \
        '(with-current-buffer "*command-centre*" evil-state)' \
        "normal"

    assert_equal "command centre major mode" \
        '(with-current-buffer "*command-centre*" major-mode)' \
        "workbench-cc-mode"

    assert_true "delivery opens first and b reaches the reference board" \
        '(let ((deadline (+ (float-time) 5)))
           (while (and (not workbench-cc--data) (< (float-time) deadline))
             (accept-process-output nil 0.05))
           (with-selected-window (get-buffer-window "*command-centre*" t)
             (and (eq workbench-delivery--page (quote overview))
                  (eq (key-binding "b") (quote workbench-delivery-board))
                  (progn (call-interactively (key-binding "b"))
                         (eq workbench-delivery--page (quote board))))))'

    # Exercise the original opt-in five-column renderer and team fallback too.
    assert_true "legacy board can still be selected independently" \
        '(progn (setq workbench/command-centre-view (quote jira-canvas)
                      workbench-cc--data nil)
                (workbench-cc-refresh) t)'
    assert_true "command centre renders the fixture board after refresh" \
        '(let ((deadline (+ (float-time) 4)))
           (while (and (not workbench-cc--data) (< (float-time) deadline))
             (accept-process-output nil 0.05))
           (with-selected-frame (seq-find (function display-graphic-p) (frame-list))
             (with-current-buffer "*command-centre*"
               (if (workbench-cc-canvas-available-p)
                   (let* ((state workbench-cc-canvas--state)
                          (model (plist-get state :model))
                          (columns (plist-get model :columns))
                          (wip (plist-get model :wip))
                          (image (get-text-property (point-min) (quote display))))
                     (and (workbench-cc-canvas-active-p)
                          (eq (plist-get (cdr image) :type) (quote canvas))
                          (> (car (image-size image t)) 0)
                          (equal (mapcar (lambda (col) (plist-get col :count)) columns)
                                 (quote (1 1 1 1 6)))
                          (equal (plist-get (car (plist-get (car columns) :tickets)) :summary)
                                 "Sort alerts, then triage")
                          (equal (plist-get model :stale-keys) (quote ("WB-19")))
                          (equal (plist-get wip :team) 1)
                          (equal (plist-get wip :board) 2)))
                 (and (eq (workbench-cc--effective-view) (quote team-lead))
                      (string-match-p "Review dashboard navigation" (buffer-string))
                      (string-match-p "Document project shortcuts" (buffer-string))
                      (not (null (string-match-p "Restore the previous layout" (buffer-string)))))))))'

    assert_true "board shortcuts stay local and reach off-screen tickets" \
        '(with-selected-window (get-buffer-window "*command-centre*" t)
           (if (not (workbench-cc-canvas-available-p))
               (and (not (workbench-cc-canvas-active-p))
                    (eq (key-binding "i") (quote workbench-cc--inspect-ticket-at-point))
                    (not (eq (key-binding "/") (quote workbench-cc-canvas-find)))
                    (not (eq (key-binding (kbd "C-s")) (quote workbench-cc-canvas-find)))
                    (not (eq (key-binding "s") (quote workbench-cc-canvas-stale))))
             (let ((selected (lambda () (plist-get workbench-cc-canvas--state :selected))))
               (unwind-protect
                   (and (equal (funcall selected) "WB-12")
                        (eq (key-binding "s") (quote workbench-cc-canvas-stale))
                        (eq (key-binding "/") (quote workbench-cc-canvas-find))
                        (eq (key-binding (kbd "C-s")) (quote workbench-cc-canvas-find))
                        (eq (key-binding "i") (quote workbench-cc-canvas-info))
                        (eq (key-binding [next]) (quote workbench-cc-canvas-page-down))
                        (eq (key-binding [wheel-down]) (quote workbench-cc-canvas-wheel))
                        (let ((inhibit-message nil)
                              (log (get-buffer-create "*Messages*")))
                          (let ((start (with-current-buffer log (point-max))))
                            (call-interactively (key-binding "s"))
                            (and (equal (funcall selected) "WB-19")
                                 (string-match-p "WB-19.*Check the ticket link" (or (current-message) ""))
                                 (not (with-current-buffer log
                                        (save-excursion
                                          (goto-char start)
                                          (search-forward "Check the ticket link" nil t)))))))
                        (progn
                          (cl-letf (((symbol-function (quote completing-read))
                                     (lambda (_prompt options &rest _)
                                       (car (seq-find (lambda (c) (equal (cdr c) "WB-6"))
                                                      options)))))
                            (call-interactively (key-binding "/")))
                          (equal (funcall selected) "WB-6"))
                        (progn (call-interactively (key-binding (kbd "TAB")))
                               (equal (funcall selected) "WB-20"))
                        (let ((workbench-cc-canvas--state nil))
                          (and (not (eq (key-binding "s") (quote workbench-cc-canvas-stale)))
                               (not (eq (key-binding "/") (quote workbench-cc-canvas-find))))))
                 (workbench-cc-canvas-select "WB-12")))))'

    assert_true "RET and a click use the ticket under the actual Canvas pixels" \
        '(with-selected-window (get-buffer-window "*command-centre*" t)
           (if (not (workbench-cc-canvas-available-p))
               (eq (key-binding (kbd "RET")) (quote workbench-cc--open-ticket-at-point))
             (let* ((layout (plist-get workbench-cc-canvas--state :layout))
                    (card (seq-some (lambda (col) (car (plist-get col :cards)))
                                    (plist-get layout :columns)))
                    (rect (plist-get card :rect))
                    (scale (plist-get layout :k))
                    (pos (posn-at-x-y (+ 8 (/ (nth 0 rect) scale))
                                      (+ 8 (/ (nth 1 rect) scale))))
                    opened)
               (unwind-protect
                   (cl-letf (((symbol-function (quote start-process))
                              (lambda (_name _buffer &rest args) (push args opened))))
                     (call-interactively (key-binding (kbd "RET")))
                     (funcall (key-binding [mouse-1]) (list (quote mouse-1) pos))
                     (equal opened (list (list "jira" "open" (plist-get card :key))
                                         (list "jira" "open" "WB-12"))))
                 (workbench-cc-canvas-select "WB-12")))))'

    assert_true "zoom keys, pinch and footer clicks reflow the same board and stay local" \
        '(with-selected-window (get-buffer-window "*command-centre*" t)
           (if (not (workbench-cc-canvas-available-p))
               (and (not (eq (key-binding "-") (quote workbench-cc-canvas-zoom-out)))
                    (not (eq (key-binding "0") (quote workbench-cc-canvas-fit)))
                    (not (eq (key-binding [pinch]) (quote workbench-cc-canvas-pinch))))
             (let ((key (plist-get workbench-cc-canvas--state :selected))
                   (image (plist-get workbench-cc-canvas--state :image))
                   (automatic (workbench-cc-canvas--current-zoom))
                   (zoom (lambda () (plist-get (plist-get workbench-cc-canvas--state :layout) :zoom)))
                   (press (lambda (key) (call-interactively (key-binding (kbd key))))))
               (unwind-protect
                   (and (eq (key-binding (kbd "s--")) (quote workbench-cc-canvas-zoom-out))
                        (eq (key-binding (kbd "C-x C-=")) (quote workbench-cc-canvas-zoom-in))
                        (eq (key-binding (kbd "s-0")) (quote workbench-cc-canvas-fit))
                        ;; Start the key sequence from a known preset even on a 4K display.
                        (progn (workbench-cc-canvas--set-zoom 100)
                               (funcall press "-") (funcall press "-") (= (funcall zoom) 75))
                        (progn (funcall press "+") (= (funcall zoom) 85))
                        (progn (funcall press "=") (= (funcall zoom) 100))
                        (progn
                          (redisplay t)
                          (let ((pos (posn-at-point
                                      (text-property-any (point-min) (point-max)
                                                         (quote workbench-cc-zoom-step) -1))))
                            (funcall (key-binding [mouse-1]) (list (quote mouse-1) pos)))
                          (= (funcall zoom) 85))
                        (progn
                          (funcall (key-binding [pinch])
                                   (list (quote pinch) (posn-at-point (point-min)) 0.0 0.0 1.18 0.0))
                          (= (funcall zoom) 100))
                        (eq image (get-text-property (point-min) (quote display)))
                        (equal key (plist-get workbench-cc-canvas--state :selected))
                        (progn (funcall press "0")
                               (and (null workbench-cc-canvas-zoom) (= automatic (funcall zoom)))))
                 (workbench-cc-canvas-fit)))))'

    # A 4K window forces an 8K buffer here. Allow for allocation, zoom,
    # two selections and restoration together, only for this stress case.
    TIMEOUT=15 assert_true "a HiDPI refresh fits both axes and the rightmost visible card opens correctly" \
        '(with-selected-window (get-buffer-window "*command-centre*" t)
           (or (not (workbench-cc-canvas-available-p))
               (let* ((key (plist-get workbench-cc-canvas--state :selected))
                      (width (car workbench-cc--last-viewport))
                      (height (cadr workbench-cc--last-viewport))
                      (k (if (and (not (memq window-system (quote (ns mac))))
                                  (memq (quote scale) (image-transforms-p))) 2 1))
                      opened)
                 (unwind-protect
                     (let ((workbench-cc-canvas-pixel-scale 2) (image-scaling-factor 1.75))
                       (workbench-cc-redraw)
                       (workbench-cc-canvas-zoom-out)
                       (redisplay t)
                       (let* ((layout (plist-get workbench-cc-canvas--state :layout))
                              (image (plist-get workbench-cc-canvas--state :image))
                              (lane (car (last (plist-get layout :columns))))
                              (card (car (last (plist-get lane :cards))))
                              (rect (plist-get card :rect))
                              (pos (posn-at-x-y (- (/ (+ (nth 0 rect) (nth 2 rect)) k) 6)
                                                (- (/ (+ (nth 1 rect) (nth 3 rect)) k) 6))))
                         (and (= (plist-get (cdr image) :data-width) (* k width))
                              (= (plist-get (cdr image) :data-height) (* k height))
                              (equal (image-size image t) (cons width height))
                              (<= width (window-body-width nil t))
                              (< height (window-body-height nil t))
                              (pos-visible-in-window-p (1- (point-max)))
                              (equal (plist-get workbench-cc-canvas--state :selected) key)
                              (cl-letf (((symbol-function (quote workbench-cc--open-ticket))
                                         (lambda (issue) (setq opened issue))))
                                (funcall (key-binding [mouse-1]) (list (quote mouse-1) pos))
                                (equal opened (plist-get card :key))))))
                   (workbench-cc-canvas-select key)
                   (workbench-cc-canvas-fit)
                   (workbench-cc-redraw)))))'

    assert_true "the shared Canvas fits a second window and retains selection on return" \
        '(with-selected-window (get-buffer-window "*command-centre*" t)
           (or (not (workbench-cc-canvas-available-p))
               (let ((key (plist-get workbench-cc-canvas--state :selected))
                     (owner (current-buffer)))
                 (unwind-protect
                     (save-window-excursion
                       (delete-other-windows)
                       (let ((other (split-window-right)))
                         (set-window-buffer other owner)
                         (workbench-cc-redraw)
                         (redisplay t)
                         (let* ((image (get-text-property (point-min) (quote display)))
                                (size (image-size image t)))
                           (and (eq (plist-get (cdr image) :type) (quote canvas))
                                (equal key (plist-get workbench-cc-canvas--state :selected))
                                (<= (car size) (window-body-width other t))
                                (<= (cdr size) (window-body-height other t))
                                (not (workbench-cc--needs-resize-p other))))))
                   (workbench-cc-redraw)))))'
}

test_cc_refresh() {
    info "── Command Centre Refresh ──"

    if [[ "$PROFILE" != "work" ]]; then
        info "(skipped — work profile only)"
        return
    fi

    assert_true "Jira separates an empty queue from an offline service" \
        '(and (null (workbench-jira--fetch-team-by-status "Empty"))
              (workbench-jira-error-p (workbench-jira--fetch-team-by-status "Offline")))'

    assert_true "Jira reads parent and latest comment from one plain issue view" \
        '(equal (workbench-jira--ticket-details "WB-12")
                (quote (:parent "WB-1" :author "Taylor" :date "Wed, 24 Nov 21"
                        :comment "Ready for review")))'

    assert_true "the individual view dates comments independently of ticket updates" \
        '(let* ((data (workbench-cc--collect-all))
                (ticket (car (plist-get data :tickets))))
           (and (equal (plist-get ticket :key) "WB-12")
                (> (plist-get ticket :days-stale) 2)
                (eq (cdr (workbench-cc--comment-status ticket)) (quote warning))))'

    # CC fetch was triggered (data may still be loading)
    assert_not_nil "CC fetch was triggered or has data" \
        '(or workbench-cc--data (gethash (quote cc) workbench-async--processes))'

    assert_true "quiet CLI checks and an idle Docker daemon count as running" \
        '(let ((services (workbench-cc--infra-status)))
           (and (eq (plist-get services :colima) t)
                (eq (plist-get services :docker) t)
                (null (plist-get services :containers))))'

    assert_true "team board redraw keeps the selected ticket after it moves" \
        '(with-current-buffer "*command-centre*"
           (unwind-protect
               (progn
                 (workbench-cc--render-team-lead
                  (quote (:time "now" :wip ((:key "WB-12" :summary "Review")))))
                 (search-forward "Review")
                 (workbench-cc--render-team-lead
                  (quote (:time "later" :done ((:key "WB-12" :summary "Review")))))
                 (equal (get-text-property (point) (quote workbench-cc-ticket-key)) "WB-12"))
             (workbench-cc--render-current)))'

    assert_true "refresh keeps an Attention duplicate in the same queue" \
        '(with-current-buffer "*command-centre*"
           (let ((data (quote (:time "now" :wip ((:key "WB-12" :summary "Review"))
                               :attention ((:key "WB-12" :reason "Check in" :days 4))))))
             (unwind-protect
                 (progn
                   (workbench-cc--render-team-lead data)
                   (goto-char (point-min))
                   (search-forward "Check in")
                   (workbench-cc--render-team-lead data)
                   (and (string-search "Check in" (thing-at-point (quote line) t)) t))
               (workbench-cc--render-current))))'

    assert_true "Tab cycles through complete team tickets and wraps backwards" \
        '(with-current-buffer "*command-centre*"
           (unwind-protect
               (progn
                 (workbench-cc--render-team-lead
                  (quote (:time "now" :wip ((:key "WB-12" :summary "Review"
                                             :comment-snippet "Checked"))
                          :next ((:key "WB-16" :summary "Document")))))
                 ;; A previous redraw can have preserved a selected ticket.
                 (goto-char (point-min))
                 (call-interactively (key-binding (kbd "TAB")))
                 (and (equal (workbench-cc--ticket-on-line) "WB-12")
                      (search-forward "Checked" nil t)
                      (equal (workbench-cc--ticket-on-line) "WB-12")
                      (progn
                        (goto-char (point-min))
                        (call-interactively (key-binding [backtab]))
                        (equal (workbench-cc--ticket-on-line) "WB-16"))))
             (workbench-cc--render-current)))'

    assert_true "shared boards keep separate team and IC selections on redraw" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (save-window-excursion
             (let ((workbench-cc--buffer-name "*test-shared-cc*")
                   (data (quote (:time "now" :wip ((:key "WB-12" :summary "Review"))
                                 :done ((:key "WB-16" :summary "Document")))))
                   (long (list :time "now" :infra (list :containers (make-list 90 "fixture")))))
               (unwind-protect
                   (progn
                     (delete-other-windows)
                     (switch-to-buffer (workbench-cc--render-team-lead data))
                     (let ((other (split-window-below)))
                       (with-selected-window other (search-forward "Document"))
                       (search-forward "Review")
                       (workbench-cc--render-team-lead data)
                       (and (equal (workbench-cc--ticket-on-line) "WB-12")
                            (with-selected-window other
                              (equal (workbench-cc--ticket-on-line) "WB-16"))
                            (if (image-type-available-p (quote svg))
                                (progn
                                  (workbench-cc--render-svg long 720 320 1)
                                  (with-selected-window other (forward-line 12))
                                  (forward-line 4)
                                  (workbench-cc--render-svg long 720 320 1)
                                  (and (= (line-number-at-pos) 5)
                                       (= (line-number-at-pos (window-point other)) 13)))
                              (let ((ic (list :time "now" :tickets (plist-get data :wip)
                                              :done (plist-get data :done))))
                                (workbench-cc--render ic)
                                (goto-char 1)
                                (search-forward "Review")
                                (with-selected-window other (goto-char 1) (search-forward "Document"))
                                (workbench-cc--render ic)
                                (and (equal (workbench-cc--ticket-on-line) "WB-12")
                                     (with-selected-window other
                                       (equal (workbench-cc--ticket-on-line) "WB-16"))))))))
                 (when (get-buffer workbench-cc--buffer-name)
                   (kill-buffer workbench-cc--buffer-name))))))'

    # A child frame can precede the main client in frame-list.
    assert_true "long IC board is navigable beyond one frame" \
        '(with-selected-frame (seq-find (lambda (frame)
                                         (and (display-graphic-p frame) (frame-visible-p frame)
                                              (not (frame-parent frame))))
                                       (frame-list))
           (save-window-excursion
             ;; The resize timer uses the active view and its cache. Both
             ;; must belong to this fixture, even if the last test used PACE.
             (let ((workbench-cc--buffer-name "*test-tall-cc*")
                   (workbench/command-centre-view (quote ic))
                   (workbench-cc--data nil)
                   svg)
               (unwind-protect
                   (progn
                     (delete-other-windows)
                     (switch-to-buffer (get-buffer-create workbench-cc--buffer-name))
                     ;; Fixed data can fit in one tall frame. Force overflow
                     ;; for both the two-column SVG and the native text view.
                     (setq svg (nth 2 (workbench-cc--viewport (selected-window)))
                           workbench-cc--data
                           (if svg
                               (list :time "today" :infra
                                     (list :containers
                                           (make-list (max 90 (ceiling (window-body-height nil t) 8))
                                                      "fixture")))
                             (list :time "today" :commits
                                   (make-list (max 90 (* 2 (window-body-height)))
                                              (quote (:repo "Workbench" :time "now" :msg "Review"))))))
                     ;; Expand from a split, then wait for the real deferred
                     ;; repaint before checking overflow and scrolling.
                     (let ((other (split-window-below)))
                       (workbench-cc--render-current)
                       (delete-window other))
                     (workbench-cc--on-resize)
                     (let ((deadline (+ (float-time) 2)))
                       (while (and workbench-view--resize-timer (< (float-time) deadline))
                         (sit-for 0.03)))
                     (redisplay t)
                     (and (not workbench-view--resize-timer)
                          (equal workbench-cc--last-viewport (workbench-cc--viewport (selected-window)))
                          (> (count-lines (point-min) (point-max)) 20)
                          (not (pos-visible-in-window-p (1- (point-max))))
                          (if svg
                              (let ((slice (get-text-property (point-min) (quote display))))
                                (eq (image-property (cadr slice) :type) (quote svg)))
                            (and (not (nth 2 workbench-cc--last-viewport))
                                 (string-search "Review" (buffer-string))))
                          (progn (scroll-up-command) (redisplay t)
                                 (> (window-start) (point-min)))))
                 (when (get-buffer workbench-cc--buffer-name)
                   (kill-buffer workbench-cc--buffer-name))))))'

    assert_true "a narrow IC split keeps tickets navigable without an image" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (save-window-excursion
             (let ((workbench-cc--buffer-name "*test-compact-cc*")
                   (workbench/command-centre-view (quote ic))
                   (workbench-cc--data
                    (quote (:time "today" :tickets ((:key "WB-12" :summary "Review"))))))
               (unwind-protect
                   (progn
                     (delete-other-windows)
                     (switch-to-buffer (get-buffer-create workbench-cc--buffer-name))
                     (split-window-right (min 35 (/ (window-total-width) 2)))
                     (workbench-cc--render-current)
                     (and (not truncate-lines) (search-forward "Review" nil t)
                          (equal (workbench-cc--ticket-on-line) "WB-12")
                          (search-forward "[RET]" nil t) t))
                 (when (get-buffer workbench-cc--buffer-name)
                   (kill-buffer workbench-cc--buffer-name))))))'

    # R key in CC is bound to refresh
    assert_equal "R in CC buffer → refresh" \
        '(with-current-buffer "*command-centre*"
           (key-binding "R"))' \
        "workbench-cc-refresh"

    # r key in CC is bound to redraw
    assert_equal "r in CC buffer → redraw" \
        '(with-current-buffer "*command-centre*"
           (key-binding "r"))' \
        "workbench-cc-redraw"
}
