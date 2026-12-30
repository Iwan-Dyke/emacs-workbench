# shellcheck shell=bash
# Sourced by test/run-behaviour-tests.sh in the disposable test environment.

test_repos_workspace() {
    info "── Repos Workspace ──"

    # SPC w g keybinding exists
    assert_equal "SPC w g → open-repos" \
        '(lookup-key doom-leader-map "wg")' \
        "workbench/open-repos"

    # Function exists and is interactive
    assert_true "workbench/open-repos is a command" \
        '(commandp #'"'"'workbench/open-repos)'

    # Open repos workspace (scanning may take a few seconds)
    local result
    local saved_timeout="$TIMEOUT"
    TIMEOUT=15
    eval_or_fail "open repos workspace" '
      (with-selected-frame (seq-find #'"'"'display-graphic-p (frame-list))
        (condition-case err
          (progn (workbench/open-repos) "ok")
          (error (format "ERROR: %S" err))))' result || { TIMEOUT="$saved_timeout"; return; }
    TIMEOUT="$saved_timeout"

    if [[ "$result" == '"ok"' ]]; then
        pass "repos workspace opens"
    else
        fail "repos workspace opens (got: $result)"
        return
    fi

    assert_true "initial repository scan completes" \
        '(let ((deadline (+ (float-time) 3)))
           (while (and (gethash (quote repos) workbench-async--processes)
                       (< (float-time) deadline))
             (accept-process-output nil 0.05))
           (and (not (gethash (quote repos) workbench-async--processes))
                (not (null workbench-repos--statuses))))'

    # Buffer exists and is in correct mode
    assert_true "repos buffer exists" \
        '(buffer-live-p (get-buffer "*repos*"))'

    assert_equal "repos buffer mode" \
        '(with-current-buffer "*repos*" major-mode)' \
        "workbench-repos-mode"

    assert_equal "repos buffer evil state is normal" \
        '(with-current-buffer "*repos*" evil-state)' \
        "normal"

    # Buffer has content (repos found under ~/code)
    assert_true "repos buffer has content" \
        '(> (with-current-buffer "*repos*" (buffer-size)) 50)'

    # Buffer is read-only
    assert_not_nil "repos buffer is read-only" \
        '(with-current-buffer "*repos*" buffer-read-only)'

    assert_equal "point starts on the fixture checkout" \
        '(with-current-buffer "*repos*" (workbench-repos--path-at-point))' \
        "\"$WORKBENCH_TEST_ROOT\""

    # The harness clones tracked sources only, so the fixture launcher has no reader.
    assert_true "Chiasmus offers setup from Repos and Evil S n declines without installing" \
        '(with-selected-window (get-buffer-window "*repos*" t)
           (let* ((root (getenv "WORKBENCH_TEST_ROOT"))
                  (workbench-trace-program (expand-file-name "bin/workbench" root))
                  (deps (expand-file-name "tools/chiasmus/node_modules" root)))
             (execute-kbd-macro (kbd "SPC c g"))
             (set-buffer (window-buffer))
             (with-timeout (3 (error "Missing reader check timed out"))
               (while (gethash (current-buffer) workbench-async--processes)
                 (accept-process-output nil 0.05)))
             (and (derived-mode-p (quote workbench-chiasmus-mode))
                  (or (string-search "S   Set up" (buffer-string))
                      (string-search "Node.js" (buffer-string)))
                  (eq (key-binding "S") (quote workbench/chiasmus-setup))
                  (progn (execute-kbd-macro (kbd "S n q"))
                         (set-buffer (window-buffer))
                         (and (derived-mode-p (quote workbench-repos-mode))
                              (equal root (workbench-repos--path-at-point))
                              (not (file-exists-p deps)))))))'

    assert_true "Repos filters work from the keyboard and from real Canvas target coordinates" \
        '(with-selected-window (get-buffer-window "*repos*" t)
           (workbench-repos--redraw)
           (let ((checkout (workbench-repos--path-at-point)))
             (unwind-protect
                 (and (progn (call-interactively (key-binding "4"))
                             (eq workbench-repos--current-filter (quote behind)))
                      (progn (call-interactively (key-binding "1"))
                             (equal checkout (workbench-repos--path-at-point)))
                      (or (not (workbench-canvas-available-p))
                          (and (eq (plist-get (cdr workbench-panel--image) :type) (quote canvas))
                               (= 6 (length workbench-panel--hits))
                               (let* ((hit (nth 2 (reverse workbench-panel--hits)))
                                      (unit (/ (nth 1 workbench-panel--layout) 100.0)))
                                 (funcall (workbench-panel--target
                                           (* unit (+ 5 (nth 0 hit))) (* unit (+ 5 (nth 1 hit)))))
                                 (eq workbench-repos--current-filter (quote clean))))))
               (workbench-repos-reset-filters))))'

    assert_true "Repos fills a single pane and shares its Canvas background with native rows" \
        '(with-selected-window (get-buffer-window "*repos*" t)
           (or (not (workbench-canvas-available-p))
               (let* ((margins (window-margins))
                      (body (window-body-width nil t))
                      (image (car (image-size workbench-panel--image t))))
                 (and (not (bound-and-true-p solaire-mode))
                      (<= (or (car margins) 0) 2)
                      (<= (or (cdr margins) 0) 2)
                      ;; Two safety pixels plus fractional zoom rounding.
                      (<= 1 (- body image) 4)
                      (= workbench-repos--rendered-width (window-body-width))))))'

    assert_true "larger text keeps every Repos row on one line and preserves checkout through view changes" \
        '(with-selected-window (get-buffer-window "*repos*" t)
           (save-window-excursion
             (let ((other (split-window-right 72))
                   (path (workbench-repos--path-at-point))
                   (rows workbench-repos--statuses))
               (set-window-buffer other (get-buffer-create "*scratch*"))
               (unwind-protect
                   (progn
                     (call-interactively (key-binding "+"))
                     (redisplay t)
                     (and (or (not workbench-panel--image)
                              (< (car (image-size workbench-panel--image t)) (window-body-width nil t)))
                          (<= workbench-repos--rendered-width
                              (floor (window-body-width nil t) (window-font-width)))
                          (= 1 (count-screen-lines (line-beginning-position) (line-end-position)))
                          (progn (call-interactively (key-binding (kbd "C-c v")))
                                 (and (not workbench-panel--image)
                                      (equal path (workbench-repos--path-at-point))))
                          (progn (call-interactively (key-binding (kbd "C-c v")))
                                 (and (eq rows workbench-repos--statuses)
                                      (equal path (workbench-repos--path-at-point))))))
                 (call-interactively (key-binding "0"))))))'

    assert_true "empty search explains how to recover and c restores the checkout" \
        '(with-current-buffer "*repos*"
           (setq workbench-repos--current-search "no-such-checkout")
           (workbench-repos--redraw)
           (and (string-match-p "No matches" (buffer-string))
                (eq (key-binding "c") (quote workbench-repos-reset-filters))
                (progn
                  (call-interactively (key-binding "c"))
                  (equal (workbench-repos--path-at-point)
                         (getenv "WORKBENCH_TEST_ROOT")))))'

    assert_true "a narrow split keeps status, sync and row details available" \
        '(with-selected-window (get-buffer-window "*repos*" t)
           (save-window-excursion
             (with-current-buffer "*repos*"
               (let ((other (split-window-right 50))
                     (path (workbench-repos--path-at-point))
                     (deadline (+ (float-time) 2)))
                 (set-window-buffer other (get-buffer-create "*scratch*"))
                 (while (and (not (eq workbench-repos--rendered-width (window-body-width)))
                             (< (float-time) deadline))
                   (redisplay t)
                   (accept-process-output nil 0.05))
                 (and (eq workbench-repos--rendered-width (window-body-width))
                      (string-match-p "Status +Sync" (buffer-string))
                      (not (string-match-p "Last Commit" (buffer-string)))
                      (equal path (workbench-repos--path-at-point))
                      (eq (key-binding "i") (quote workbench-repos-info))
                      (not (null (string-match-p "emacs-workbench"
                                                 (call-interactively (key-binding "i"))))))))))'

    assert_true "the active Repos row stays highlighted after a background redraw" \
        '(with-selected-window (get-buffer-window "*repos*" t)
           (workbench-repos--redraw)
           (and (bound-and-true-p lin-mode) (overlayp hl-line-overlay)
                (eq (overlay-get hl-line-overlay (quote window)) (selected-window))
                (eq (cadr (assq (overlay-get hl-line-overlay (quote face))
                                face-remapping-alist))
                    (quote workbench-selected-row))
                (or (not (workbench-view-graphics-p))
                    (zerop (or (car (window-fringes)) 0))
                    (equal (get-text-property 0 (quote display)
                                              (overlay-get hl-line-overlay (quote before-string)))
                           (quote (left-fringe right-triangle font-lock-keyword-face))))
                (= (overlay-start hl-line-overlay) (line-beginning-position))
                (> (overlay-end hl-line-overlay) (point))))'

    assert_true "one Repos buffer fits both windows without competing resizes" \
        '(with-selected-window (get-buffer-window "*repos*" t)
           (save-window-excursion
             (let ((other (split-window-right -36)))
               (set-window-buffer other (current-buffer))
               (workbench-repos--redraw)
               (and (= workbench-repos--rendered-width
                       (min (window-body-width other) (window-body-width)))
                    (not (workbench-repos--needs-resize-p other))
                    (not (workbench-repos--needs-resize-p (selected-window)))
                    (with-selected-window other
                      (equal (workbench-repos--path-at-point)
                             (getenv "WORKBENCH_TEST_ROOT")))))))'

    assert_true "Repos expands when the narrow copy switches buffers" \
        '(with-selected-window (get-buffer-window "*repos*" t)
           (save-window-excursion
             (let ((other (split-window-right -36))
                   (deadline (+ (float-time) 2)))
               (set-window-buffer other (current-buffer))
               (workbench-repos--redraw)
               (redisplay t)
               (let ((narrow workbench-repos--rendered-width))
                 (set-window-buffer other (get-buffer-create "*scratch*"))
                 (while (and (= workbench-repos--rendered-width narrow)
                             (< (float-time) deadline))
                   (redisplay t)
                   (accept-process-output nil 0.05))
                 (and (> workbench-repos--rendered-width narrow)
                      (not (workbench-repos--needs-resize-p (selected-window)))
                      (equal (workbench-repos--path-at-point)
                             (getenv "WORKBENCH_TEST_ROOT")))))))'

    assert_true "local Repos actions stay identifiable over the selected table row" \
        '(with-selected-window (get-buffer-window "*repos*" t)
           (let ((rows (workbench-actions--choices)))
             (and (equal (workbench-action-keys (cdr (assoc "Open selected repo" rows)))
                         (list "RET"))
                  (equal (workbench-action-keys (cdr (assoc "Git status for selected repo" rows)))
                         (list "g"))
                  (cl-every
                   (lambda (entry)
                     (let ((action (cdr (assoc (cadr entry) rows))))
                       (and action (equal (workbench-action-keys action) (list (car entry)))
                            (eq (workbench-action-command action) (key-binding (car entry))))))
                   (quote (("1" "Show all repos") ("2" "Show dirty repos") ("6" "Show unknown repos")
                           ("r" "Refresh repos locally") ("f" "Cycle repo filter")
                           ("s" "Change repo sort order") ("c" "Clear repo search and filter")
                           ("!" "Find next failed repo") ("x" "Stop pending repo operations")
                           ("P" "Preview all eligible repo pulls")))))))'

    assert_true "the selected Repos row opens Magit and restores the same checkout" \
        '(with-selected-window (get-buffer-window "*repos*" t)
           (let ((path (workbench-repos--path-at-point)))
             (call-interactively (key-binding "g"))
             (and (derived-mode-p (quote magit-status-mode))
                  (file-equal-p default-directory path)
                  (progn
                    (workbench/toggle-popup-magit)
                    (equal (workbench-repos--path-at-point) path)))))'

    assert_true "Return opens the selected project and Repos remembers it" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (set-buffer (window-buffer))
           (let ((path (workbench-repos--path-at-point)))
             (call-interactively (key-binding (kbd "RET")))
             (let ((opened (file-equal-p (gethash (+workspace-current-name)
                                                  workbench--workspace-directories) path)))
               (workbench/open-repos)
               (and opened (equal (workbench-repos--path-at-point) path)))))'

    assert_true "SPC p o uses the selected checkout and SPC P h retains both tool panes" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (set-buffer (window-buffer))
           (let ((path (workbench-repos--path-at-point)))
             (unwind-protect
                 (progn
                   (cl-letf (((symbol-function (quote read-directory-name))
                              (lambda (prompt &rest _)
                                (error "Unexpected directory prompt %s in %s via %s"
                                       prompt major-mode (key-binding (kbd "SPC p o"))))))
                     (call-interactively (key-binding (kbd "SPC p o"))))
                   (let ((tree (workbench--treemacs-window)) (agent (workbench--project-ai-window)))
                     (workbench--select-main-window)
                     (find-file (expand-file-name "README.md" path))
                     (call-interactively (key-binding (kbd "SPC P h")))
                     (and (derived-mode-p (quote workbench-project-dashboard-mode))
                          (file-equal-p path workbench--dashboard-directory)
                          (let ((roots (treemacs-workspace->projects (treemacs-current-workspace))))
                            (and (= 1 (length roots)) (file-equal-p path (treemacs-project->path (car roots)))))
                          (file-equal-p path (buffer-local-value (quote default-directory) (window-buffer agent)))
                          (window-live-p tree) (eq tree (workbench--treemacs-window))
                          (window-live-p agent) (eq agent (workbench--project-ai-window)))))
               (workbench/open-repos))))'

    # Filter cycle works
    assert_equal "filter cycles to dirty" \
        '(with-current-buffer "*repos*"
           (setq workbench-repos--current-filter '"'"'all)
           (workbench-repos-cycle-filter)
           (substring-no-properties (symbol-name workbench-repos--current-filter)))' \
        '"dirty"'

    # Sort cycle works (s key not intercepted by evil-snipe)
    assert_equal "sort cycles to status" \
        '(with-current-buffer "*repos*"
           (setq workbench-repos--current-sort '"'"'name)
           (workbench-repos-cycle-sort)
           (substring-no-properties (symbol-name workbench-repos--current-sort)))' \
        '"status"'

    # s key resolves to our sort command, not evil-snipe
    assert_equal "s key bound to cycle-sort not snipe" \
        '(with-current-buffer "*repos*"
           (key-binding "s"))' \
        "workbench-repos-cycle-sort"

    # path-at-point returns a path on data row
    assert_not_nil "path-at-point works on data row" \
        '(with-current-buffer "*repos*"
           (setq workbench-repos--current-filter '"'"'all)
           (workbench-repos--redraw)
           (goto-char (point-min))
           (let ((found nil))
             (while (and (not found) (not (eobp)))
               (when (vtable-current-object)
                 (setq found t))
               (unless found (forward-line 1)))
             (when found (workbench-repos--path-at-point))))'

    assert_equal "pull-selected describes the local comparison and offers a fetch" \
        '(with-current-buffer "*repos*"
           (setq workbench-repos--current-filter (quote clean))
           (workbench-repos--redraw)
           (call-interactively (key-binding "p")))' \
        '"No incoming commits in local tracking data. Press [U] to fetch"'

    assert_true "F queues the filtered view and x cancels pending starts without losing selection" \
        '(with-selected-window (get-buffer-window "*repos*" t)
           (let ((workbench-repos--next-start (+ (float-time) 60))
                 (path (workbench-repos--path-at-point))
                 (deadline (+ (float-time) 4))
                 pending)
             (call-interactively (key-binding "F"))
             (setq pending (and header-line-format
                                (string-match-p "x stop queue" (workbench-repos--progress-line))))
             (call-interactively (key-binding "x"))
             (while (and workbench-repos--fetch-in-progress (< (float-time) deadline))
               (accept-process-output nil 0.05))
             (and pending (not workbench-repos--fetch-in-progress)
                  (string-match-p "fetched 0.*not started.*Stopped" workbench-repos--last-operation)
                  (equal path (workbench-repos--path-at-point)))))'

    git -C "$RUN_DIR/upstream" -c user.name="Workbench Test" -c user.email=test@example.invalid \
        commit --quiet --allow-empty -m "Test incoming update" || die "Cannot advance upstream"

    # Wait for both Git fetches and their asynchronous status refresh.
    local fetch_result
    TIMEOUT=30
    # A Git fetch may succeed even if the child cannot load its collector.
    assert_true "failed status worker preserves the selected repo and shows a retry" \
        '(with-current-buffer "*repos*"
           (let ((doom-user-dir (expand-file-name "missing/" (getenv "XDG_RUNTIME_DIR")))
                 (selected (workbench-repos--path-at-point))
                 (deadline (+ (float-time) 20)))
             (workbench-repos-fetch-all)
             (while (and workbench-repos--fetch-in-progress (< (float-time) deadline))
               (accept-process-output nil 0.05))
             (and (not workbench-repos--fetch-in-progress)
                  (string-match-p "Status refresh failed" (buffer-string))
                  (equal selected (workbench-repos--path-at-point)))))'
    eval_or_fail "fetch all runs" '
      (with-current-buffer "*repos*"
        (condition-case err
          (progn
            (workbench-repos-fetch-all)
            (let ((deadline (+ (float-time) 20)))
              (while (and workbench-repos--fetch-in-progress
                          (< (float-time) deadline))
                (accept-process-output nil 0.05)))
            (if workbench-repos--fetch-in-progress "timed-out" "ok"))
          (error (format "ERROR: %S" err))))' fetch_result || { TIMEOUT=5; return; }
    TIMEOUT=5

    if [[ "$fetch_result" == '"ok"' ]]; then
        pass "fetch all completes without error"
    else
        fail "fetch all (got: $fetch_result)"
    fi

    assert_true "successful status retry clears the warning" \
        '(with-current-buffer "*repos*"
           (not (string-match-p "Status refresh failed" (buffer-string))))'
    assert_true "fetch shows one incoming commit" \
        '(equal (plist-get (car workbench-repos--statuses) :behind) 1)'

    assert_true "cancelling a bulk pull in the action finder restores the selected checkout" \
        '(with-selected-window (get-buffer-window "*repos*" t)
           (let ((path (workbench-repos--path-at-point)) (source (current-buffer)) seen)
             (cl-letf (((symbol-function (quote yes-or-no-p))
                        (lambda (_prompt)
                          (setq seen (and path (string-search path (buffer-string))))
                          nil))
                       ((symbol-function (quote workbench-repos--schedule))
                        (lambda (&rest _) (error "Unexpected Git batch"))))
               (workbench-actions--run
                (cdr (assoc "Preview all eligible repo pulls" (workbench-actions--choices))))
               (and seen (eq (window-buffer) source)
                    (equal path (workbench-repos--path-at-point))
                    (not workbench-repos--fetch-in-progress)))))'

    # A different branch can be equally clean and just as far behind.
    local branch
    branch=$(git -C "$WORKBENCH_TEST_ROOT" branch --show-current) || die "Cannot read branch"
    git -C "$WORKBENCH_TEST_ROOT" checkout -qb alternate || die "Cannot create alternate branch"
    git -C "$WORKBENCH_TEST_ROOT" branch --set-upstream-to="origin/$branch" >/dev/null ||
        die "Cannot set alternate upstream"
    assert_true "pull refuses a different branch with the same upstream" \
        '(with-current-buffer "*repos*"
           (condition-case err
               (progn (workbench-repos-pull-selected) nil)
             (user-error (not (null (string-match-p "Checkout changed"
                                                   (error-message-string err)))))))'
    git -C "$WORKBENCH_TEST_ROOT" checkout -q "$branch" || die "Cannot restore fixture branch"

    # Modify the working tree after the scan. The stale clean row must not
    # allow a pull until the local change has been resolved.
    local draft="$WORKBENCH_TEST_ROOT/workbench-test-draft"
    printf 'uncommitted\n' > "$draft" || die "Cannot create draft"
    assert_true "pull refuses a newly dirty checkout" \
        '(with-current-buffer "*repos*"
           (condition-case err
               (progn (workbench-repos-pull-selected) nil)
             (user-error (not (null (string-match-p "dirty" (error-message-string err)))))))'
    mv "$draft" "$RUN_DIR/draft" || die "Cannot set draft aside"
    assert_true "clean pull fast-forwards and refreshes the selected row" \
        '(with-current-buffer "*repos*"
           (workbench-repos-pull-selected)
           (let ((deadline (+ (float-time) 4)))
             (while (and workbench-repos--fetch-in-progress
                         (< (float-time) deadline))
               (accept-process-output nil 0.05)))
           (let ((row (vtable-current-object)))
             (and (equal (plist-get row :path) (getenv "WORKBENCH_TEST_ROOT"))
                  (equal (plist-get row :behind) 0)
                  (equal (plist-get row :last-msg) "Test incoming update"))))'

    assert_true "pull flags stale project data until R displays the incoming commit" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (unwind-protect
               (progn
                 (+workspace-switch "dashboard-test")
                 (switch-to-buffer (get-buffer "*workbench:dashboard-test*"))
                 (and (derived-mode-p (quote workbench-project-dashboard-mode))
                      (stringp header-line-format)
                      (string-search "Press [R]" header-line-format)
                      (progn (call-interactively (key-binding "R"))
                             (let ((deadline (+ (float-time) 10)))
                               (while (and (gethash workbench--dashboard-directory workbench--dashboard-pending)
                                           (< (float-time) deadline))
                                 (accept-process-output nil 0.05)))
                             (not (and (stringp header-line-format)
                                       (string-search "Press [R]" header-line-format))))
                      (string-search "Test incoming update" (buffer-string)) t))
             (workbench/open-repos)))'

    assert_true "empty scan clears cached repos and renders the empty state" \
        '(let ((root (make-temp-file "workbench-empty-repos-" t)))
           (unwind-protect
               (progn
                 (let ((workbench-repos-roots (list root)))
                   (workbench-repos-refresh))
                 (let ((deadline (+ (float-time) 3)))
                   (while (and (gethash (quote repos) workbench-async--processes)
                               (< (float-time) deadline))
                     (accept-process-output nil 0.05)))
                 (and (null workbench-repos--statuses)
                      (with-current-buffer "*repos*"
                        (not (null (string-match-p "No repos found" (buffer-string)))))))
             (delete-directory root)))'
}
