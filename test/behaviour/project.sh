# shellcheck shell=bash
# Sourced by test/run-behaviour-tests.sh in the disposable test environment.

test_full_layout() {
    info "── Full Layout (SPC p o) ──"

    # A launch in an earlier workspace cannot count as a successful launch here.
    local marker
    for marker in "$HOME"/agent-*.log; do
        if [[ -f "$marker" ]]; then
            mv "$marker" "$RUN_DIR/" || die "Cannot archive earlier agent fixture"
        fi
    done

    # Open a project workspace with full layout from a dired buffer
    local result
    eval_or_fail "full layout opens" '
      (with-selected-frame (seq-find #'"'"'display-graphic-p (frame-list))
        (+workspace-switch "files" t)
        (dired (expand-file-name "doom" (getenv "WORKBENCH_TEST_ROOT")))
        (dired-goto-file (expand-file-name "doom/config.el" (getenv "WORKBENCH_TEST_ROOT")))
        (condition-case err
          (progn
            (workbench/open-project-workspace-full-layout)
            "ok")
          (error (format "ERROR: %S" err))))' result || return

    if [[ "$result" == '"ok"' ]]; then
        pass "full layout opens without error"
    else
        fail "full layout opens without error (got: $result)"
        return
    fi

    sleep 2  # Let vterm/treemacs settle

    # Check treemacs is visible
    assert_not_nil "treemacs window exists in layout" \
        '(with-selected-frame (seq-find #'"'"'display-graphic-p (frame-list))
           (workbench--treemacs-window))'

    assert_true "the first tree still displays the selected directory after deferred updates" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (let ((dir (expand-file-name "doom" (getenv "WORKBENCH_TEST_ROOT"))))
             (with-current-buffer (window-buffer (workbench--treemacs-window))
               (and (string-search "config.el" (buffer-string))
                    (let ((roots (treemacs-workspace->projects (treemacs-current-workspace))))
                      (and (= (length roots) 1) (file-equal-p dir (treemacs-project->path (car roots)))))))))'

    assert_true "a real Treemacs layout preserves other sessions' saved state" \
        '(and (featurep (quote treemacs)) (null treemacs-persist-file)
              (with-temp-buffer
                (insert-file-contents
                 (expand-file-name ".local/cache/treemacs-persist" (getenv "EMACSDIR")))
                (equal (buffer-string) "* Saved workspace\n")))'

    assert_true "the first Treemacs width toggle locks and the second unlocks" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (with-current-buffer (window-buffer (workbench--treemacs-window))
             (and (not window-size-fixed)
                  (progn (treemacs-toggle-fixed-width) (eq window-size-fixed (quote width)))
                  (progn (treemacs-toggle-fixed-width) (not window-size-fixed)))))'

    # Check dashboard buffer is in a window
    assert_not_nil "project dashboard visible in layout" \
        '(with-selected-frame (seq-find #'"'"'display-graphic-p (frame-list))
           (seq-some (lambda (w)
             (string-prefix-p "*workbench:" (buffer-name (window-buffer w))))
             (window-list)))'

    # Check AI pane is visible
    assert_not_nil "AI pane visible in layout" \
        '(with-selected-frame (seq-find #'"'"'display-graphic-p (frame-list))
           (seq-some (lambda (w)
             (string-prefix-p "*project-" (buffer-name (window-buffer w))))
             (window-list)))'

    assert_true "project AI fixture launches inside the Git root" \
        '(let ((log (expand-file-name
                     (format "~/agent-%s.log" (workbench--ai-command workbench/default-ai-tool)))))
           (and (file-exists-p log)
                (with-temp-buffer
                  (insert-file-contents log)
                  (equal (car (last (split-string (buffer-string) "\n" t)))
                         (getenv "WORKBENCH_TEST_ROOT")))))'

    assert_true "the root agent reads the selected subfolder with checkout-relative paths" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (save-window-excursion
             (workbench--select-main-window)
             (find-file (expand-file-name "doom/config.el" (getenv "WORKBENCH_TEST_ROOT")))
             (unwind-protect
                 (progn
                   (workbench/toggle-ai-context)
                   (select-window (workbench--project-ai-window))
                   (let* ((default-directory (file-name-as-directory (getenv "WORKBENCH_TEST_ROOT")))
                          (reply (workbench-context-query workbench/profile))
                          (view (and (stringp reply)
                                     (json-parse-string
                                      (decode-coding-string (base64-decode-string reply) (quote utf-8))
                                      :object-type (quote plist)))))
                     (and (equal "doom/" (plist-get view :scope))
                          (equal "doom/config.el" (plist-get (plist-get view :editor) :path)))))
               (workbench-context--stop))))'

    assert_true "reopening a coding layout preserves visiting files and editor splits" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (save-window-excursion
             (workbench--select-main-window)
             (let* ((root (expand-file-name "doom/" (getenv "WORKBENCH_TEST_ROOT")))
                    (file (find-file-noselect (expand-file-name "config.el" root)))
                    (editor (selected-window))
                    (other (find-file-noselect (expand-file-name "init.el" root))))
               (switch-to-buffer file)
               (let ((split (split-window-below)))
                 (set-window-buffer split other)
                 (cl-letf (((symbol-function (quote read-directory-name)) (lambda (&rest _) root)))
                   (workbench/open-project-workspace-full-layout))
                 (and (window-live-p editor) (eq file (window-buffer editor))
                      (window-live-p split) (eq other (window-buffer split)))))))'

    # Closing the tree can retire a dedicated Treemacs buffer. Retain the
    # repaired tool windows and clean up only the temporary editor split.
    assert_true "reopening with a missing tool recovers each pane around both editors" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (workbench--select-main-window)
           (let* ((root (expand-file-name "doom/" (getenv "WORKBENCH_TEST_ROOT")))
                  (file (find-file-noselect (expand-file-name "config.el" root)))
                  (editor (selected-window))
                  (dashboard (window-buffer editor))
                  (other (find-file-noselect (expand-file-name "init.el" root)))
                  (split (split-window-below)))
             (unwind-protect
                 (cl-letf (((symbol-function (quote read-directory-name)) (lambda (&rest _) root)))
                   (set-window-buffer editor file)
                   (set-window-buffer split other)
                   (seq-every-p
                    (lambda (pane)
                      (delete-window (funcall pane))
                      (workbench/open-project-workspace-full-layout)
                      (and (workbench--treemacs-window) (workbench--project-ai-window)
                           (eq editor (selected-window)) (eq file (window-buffer editor))
                           (window-live-p split) (eq other (window-buffer split))))
                    (list (function workbench--project-ai-window)
                          (function workbench--treemacs-window))))
               (when (window-live-p split) (delete-window split))
               (when (window-live-p editor) (set-window-buffer editor dashboard)))))'

    assert_true "layout retains the tree, dashboard and agent after restoring editor splits" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (and (>= (length (window-list)) 3)
                (workbench--treemacs-window) (workbench--project-ai-window)
                (seq-some (lambda (window)
                            (with-current-buffer (window-buffer window)
                              (derived-mode-p (quote workbench-project-dashboard-mode))))
                          (window-list)) t))'

    assert_true "restoring the agent keeps the chosen tree width and both editors" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (save-window-excursion
             (delete-window (workbench--project-ai-window))
             (workbench--select-main-window)
             (let ((tree (workbench--treemacs-window))
                   (editor (selected-window)))
               (window-resize tree 2 t)
               (let ((width (window-pixel-width tree))
                     (split (split-window-below)))
                 (workbench/toggle-project-ai)
                 (and (eq (selected-window) (workbench--project-ai-window))
                      (window-live-p editor) (window-live-p split)
                      (= (window-pixel-width tree) width)
                      (not (buffer-local-value (quote window-size-fixed)
                                               (window-buffer tree))))))))'

    assert_true "renaming and reopening a project keeps its dashboard and agent process" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (let* ((name (+workspace-current-name))
                  (target "renamed-project")
                  (root (gethash name workbench--workspace-directories))
                  (agent (window-buffer (workbench--project-ai-window)))
                  (process (get-buffer-process agent))
                  (dashboard (get-buffer (format "*workbench:%s*" name))))
             (unwind-protect
                 (progn
                   (+workspace-rename name target)
                   (+workspace-switch "rename-visitor" t)
                   (workbench/open-project-workspace root)
                   (and (equal (+workspace-current-name) target)
                        (eq dashboard (get-buffer "*workbench:renamed-project*"))
                        (eq agent (window-buffer (workbench--project-ai-window)))
                        (process-live-p process)
                        (eq process (get-buffer-process agent))))
               (when (and (+workspace-exists-p target) (not (+workspace-exists-p name)))
                 (+workspace-rename target name)))))'
}

test_project_dashboard() {
    info "── Project Dashboard ──"

    # Open a project dashboard directly
    local result
    eval_or_fail "open project dashboard" '
      (with-selected-frame (seq-find #'"'"'display-graphic-p (frame-list))
        (+workspace-switch "dashboard-test" t)
        (condition-case err
          (progn
            (workbench/open-project-dashboard (getenv "WORKBENCH_TEST_ROOT"))
            "ok")
          (error (format "ERROR: %S" err))))' result || return

    if [[ "$result" == '"ok"' ]]; then
        pass "project dashboard opens"
    else
        fail "project dashboard opens (got: $result)"
        return
    fi

    assert_true "a colliding project buffer retains its notes" \
        '(let ((name "*workbench:reserved-name*"))
           (unwind-protect
               (with-current-buffer (get-buffer-create name)
                 (insert "Notes to keep")
                 (cl-letf (((symbol-function (quote +workspace-current-name))
                            (lambda () "reserved-name")))
                   (condition-case nil
                       (progn (workbench/open-project-dashboard (getenv "WORKBENCH_TEST_ROOT")) nil)
                     (user-error (equal (buffer-string) "Notes to keep")))))
             (when (get-buffer name) (kill-buffer name))))'

    # Dashboard buffer should exist with expected name
    assert_true "dashboard buffer exists" \
        '(buffer-live-p (get-buffer "*workbench:dashboard-test*"))'

    assert_true "local project worker finishes and publishes the dashboard" \
        '(with-current-buffer "*workbench:dashboard-test*"
           (let ((deadline (+ (float-time) 10)))
             (while (and (gethash workbench--dashboard-directory workbench--dashboard-pending)
                         (< (float-time) deadline))
               (accept-process-output nil 0.05))
             (and workbench--dashboard-data
                  (eq workbench--dashboard-data
                      (gethash workbench--dashboard-directory workbench--dashboard-cache)))))'

    assert_true "project Canvas fits the pane and toggles to native buttons without another scan" \
        '(with-selected-window (get-buffer-window "*workbench:dashboard-test*" t)
           (let ((snapshot workbench--dashboard-data)
                 (canvas (workbench-canvas-available-p)))
             (workbench--dashboard-redraw)
             (goto-char (point-min))
             (search-forward "[s] search")
             (let ((before (workbench--dashboard-anchor)))
               (and (or (not canvas)
                        (and (eq (plist-get (cdr workbench-panel--image) :type) (quote canvas))
                             (< (car (image-size workbench-panel--image t)) (window-body-width nil t))
                             (get-text-property (point-min) (quote display))))
                    (progn (call-interactively (key-binding (kbd "C-c v")))
                           (and (not workbench-panel--image)
                                (string-search "Git" (buffer-string))
                                (equal (workbench--dashboard-anchor) before)))
                    (progn (call-interactively (key-binding (kbd "C-c v")))
                           (and (eq snapshot workbench--dashboard-data)
                                (equal (workbench--dashboard-anchor) before)
                                (not (gethash workbench--dashboard-directory workbench--dashboard-pending))
                                (or (not canvas) (not (null workbench-panel--image)))))))))'

    if command -v just >/dev/null 2>&1; then
        assert_true "the project dashboard lists recipes from its own justfile" \
            '(with-current-buffer "*workbench:dashboard-test*"
               (save-excursion
                 (goto-char (point-min))
                 (and (search-forward "Commands (justfile)" nil t)
                      (search-forward "test-behaviour" nil t)
                      (search-forward "Recent" nil t) t)))'
    fi

    # Dashboard starts in Evil normal state
    assert_equal "dashboard evil state is normal" \
        '(with-current-buffer "*workbench:dashboard-test*" evil-state)' \
        "normal"

    # Dashboard has content (overview, git, languages etc)
    assert_true "dashboard has substantial content" \
        '(> (with-current-buffer "*workbench:dashboard-test*" (buffer-size)) 200)'

    # Dashboard keybindings via composed keymap or evil
    assert_not_nil "dashboard has key R bound" \
        '(with-current-buffer "*workbench:dashboard-test*"
           (where-is-internal #'"'"'workbench/refresh-project-dashboard
             (list (current-local-map) workbench-project-dashboard-mode-map)))'

    assert_equal "dashboard s searches project files" \
        '(with-current-buffer "*workbench:dashboard-test*" (key-binding "s"))' \
        "project-find-regexp"

    assert_true "dashboard buttons match live keys and open the project README" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (save-window-excursion
             (switch-to-buffer "*workbench:dashboard-test*")
             (let ((case-fold-search nil)
                   (readme (workbench--dashboard-readme default-directory)))
               (call-interactively (key-binding "R"))
               (and (not (string-search "[error:" (buffer-string)))
                    (seq-every-p
                     (lambda (entry)
                       (goto-char (point-min))
                       (and (search-forward (format "[%s]" (car entry)) nil t)
                            (eq (key-binding (kbd (car entry))) (nth 2 entry))
                            (eq (button-get (button-at (1- (point))) (quote button-data))
                                (nth 2 entry))))
                     workbench--dashboard-actions)
                    (progn
                      (goto-char (point-min))
                      (search-forward "[r] readme")
                      (button-activate (button-at (1- (point))))
                      (file-equal-p buffer-file-name readme))))))'
}
