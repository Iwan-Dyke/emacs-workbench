# shellcheck shell=bash
# Sourced by test/run-behaviour-tests.sh in the disposable test environment.

test_files_workspace() {
    info "── Files Workspace ──"

    # Switch to files workspace
    eval_or_fail "switch to files" '
      (with-selected-frame (seq-find #'"'"'display-graphic-p (frame-list))
        (+workspace-switch "files" t)
        t)'

    sleep 1

    # Should have a dired buffer active
    assert_not_nil "files workspace has dired buffer" \
        '(with-selected-frame (seq-find #'"'"'display-graphic-p (frame-list))
           (+workspace-switch "files")
           (with-current-buffer (window-buffer (selected-window))
             (derived-mode-p (quote dired-mode))))'

    # Switch away and back — should rebuild
    eval_or_fail "switch away" '
      (with-selected-frame (seq-find #'"'"'display-graphic-p (frame-list))
        (+workspace-switch +workspaces-main t)
        t)'

    sleep 1

    eval_or_fail "switch back to files" '
      (with-selected-frame (seq-find #'"'"'display-graphic-p (frame-list))
        (+workspace-switch "files")
        t)'

    sleep 2  # Let rebuild fire (run-at-time 0)

    # Still in dired after rebuild
    assert_not_nil "files workspace still dired after re-entry" \
        '(with-selected-frame (seq-find #'"'"'display-graphic-p (frame-list))
           (with-current-buffer (window-buffer (selected-window))
             (derived-mode-p (quote dired-mode))))'
    assert_true "Files passes the selected Dirvish entry to the project opener" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (with-current-buffer (window-buffer)
             (let (result)
               (and (dirvish-curr)
                    (seq-some (lambda (path)
                                (when (and (file-directory-p path) (dired-goto-file path))
                                  (cl-letf (((symbol-function (quote workbench/open-project-workspace))
                                             (lambda (dir) (setq result dir))))
                                    (workbench/open-selected-path-as-project-workspace))
                                  (file-equal-p path result)))
                              (directory-files default-directory t "^[[:alnum:]]"))))))'
}

test_files_frames() {
    info "── Files Across Frames ──"

    assert_true "A cold startup override opens only the requested tools once, behind Home" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (with-current-buffer (window-buffer)
             (and (equal (+workspace-list-names) (quote ("Home" "web" "slides" "repos")))
                  (equal (+workspace-current-name) "Home")
                  (derived-mode-p (quote workbench-home-mode))
                  (string-prefix-p "3 of 9 open" workbench-home--summary)
                  (not (or workbench-jira--timer workbench-cc--timer
                           (get-buffer "*eww*") (buffer-live-p workbench--agent-workspace-buffer))))))'

    assert_true "Files opens on demand from Home" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (execute-kbd-macro (kbd "f"))
           (and (equal "files" (+workspace-current-name))
                (progn (workbench/open-home) (equal "Home" (+workspace-current-name)))))'

    assert_true "Repos is initialised before sharing its view across frames" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (execute-kbd-macro (kbd "r"))
           (and (equal (+workspace-current-name) "repos")
                (eq (get-buffer "*repos*") (window-buffer))
                (progn (workbench/open-home) t)))'

    if ! timeout "$TIMEOUT" emacsclient --socket-name "$SOCKET" -c -n \
            -F '((name . "Files test frame"))' > "$RUN_DIR/second-frame.log" 2>&1; then
        fail "open second frame ($(cat "$RUN_DIR/second-frame.log"))"
        return
    fi

    assert_true "Each frame has its own Home and cannot close another client's active session" \
        '(progn (load (expand-file-name "~/bin/links-steps.el") nil t)
                (load (expand-file-name "~/bin/home-steps.el") nil t)
                (wb-links-two-frames (function wb-home-frames)))'

    assert_true "Moving between displays resizes only the affected Home and preserves selection" \
        '(wb-links-two-frames (function wb-home-monitors))'

    assert_equal "Files restores a different directory and file in each frame" \
        '(let* ((frame-b (seq-find (lambda (frame)
                                    (equal (frame-parameter frame (quote name)) "Files test frame"))
                                  (frame-list)))
                (frame-a (seq-find (lambda (frame)
                                    (and (display-graphic-p frame) (not (eq frame frame-b))))
                                  (frame-list)))
                (root (make-temp-file (expand-file-name "files-frames-" (getenv "XDG_RUNTIME_DIR")) t))
                (dir-a (expand-file-name "a/" root))
                (dir-b (expand-file-name "b/" root))
                (file-a (expand-file-name "selected-a.txt" dir-a))
                (file-b (expand-file-name "selected-b.txt" dir-b)))
           (cl-labels ((remember (frame home directory file)
                         (with-selected-frame frame
                           (+workspace-switch home t)
                           (+workspace-switch "files")
                           (workbench/open-files-full-frame directory file)
                           (workbench--files-track-point-now)
                           (+workspace-switch home)))
                       (restored-p (frame directory file)
                         (let ((window (frame-selected-window frame)))
                           (with-current-buffer (window-buffer window)
                             (and (derived-mode-p (quote dired-mode))
                                  (equal default-directory directory)
                                  (save-excursion
                                    (goto-char (window-point window))
                                    (equal (dired-get-filename nil t) file))))))
                       (restore (frame home directory file)
                         (with-selected-frame frame (+workspace-switch "files"))
                         (let ((deadline (+ (float-time) 1.25))
                               restored)
                           (while (and (not (setq restored (restored-p frame directory file)))
                                       (< (float-time) deadline))
                             (accept-process-output nil 0.05))
                           ;; Redisplay can call the window hook with a different
                           ;; client selected. Keep the original listing and frame.
                           (when restored
                             (let ((window (frame-selected-window frame)))
                               (with-selected-frame (if (eq frame frame-a) frame-b frame-a)
                                 (with-current-buffer (window-buffer window)
                                   (dirvish-winbuf-change-h window)))
                               (setq restored (and (frame-live-p frame)
                                                   (restored-p frame directory file)))))
                           (with-selected-frame frame (+workspace-switch home))
                           restored)))
             (dolist (entry (list (cons dir-a file-a) (cons dir-b file-b)))
               (make-directory (car entry))
               (write-region "selected" nil (cdr entry) nil (quote silent))
               (write-region "other" nil (expand-file-name "other.txt" (car entry))
                             nil (quote silent)))
             (remember frame-a "files-frame-a" dir-a file-a)
             (remember frame-b "files-frame-b" dir-b file-b)
             (list (restore frame-a "files-frame-a" dir-a file-a)
                   (restore frame-b "files-frame-b" dir-b file-b))))' \
        "(t t)"

    assert_true "Slides returns two clients to different workspaces in reverse order" \
        '(progn (load (expand-file-name "~/bin/links-steps.el") nil t)
                (wb-links-two-frames (function wb-slides-frame-routes)))'
    assert_true "Web keeps independent pages and returns each client to its own workspace" \
        '(progn (load (expand-file-name "~/bin/web.el") nil t)
                (wb-links-two-frames (function wb-web-frame-routes)))'
    if [[ "$PROFILE" == personal ]]; then
        assert_true "Resume keeps an independent selection and origin in each client" \
            '(wb-links-two-frames (function wb-links-frame-selections))'
    fi

    assert_equal "Files reopens at the closest parent when a remembered folder is removed" \
        '(let* ((frame (seq-find (lambda (f) (equal (frame-parameter f (quote name))
                                                      "Files test frame"))
                                 (frame-list)))
                (root (make-temp-file (expand-file-name "files-parent-" (getenv "XDG_RUNTIME_DIR")) t))
                (moved (expand-file-name "moved/nested/" root))
                (deadline (+ (float-time) 1.5))
                restored)
           (with-selected-frame frame
             (set-frame-parameter frame (quote workbench-files-position)
                                  (cons moved (expand-file-name "file.txt" moved)))
             (+workspace-switch "files")
             (while (and (not restored) (< (float-time) deadline))
               (accept-process-output nil 0.05)
               (with-current-buffer (window-buffer (frame-selected-window frame))
                 (setq restored (and (derived-mode-p (quote dired-mode))
                                     (file-equal-p default-directory root)))))
             (+workspace-switch "files-frame-b"))
           restored)' \
        "t"

    assert_equal "two clients in the same workspace restore their own popup layouts" \
        '(let ((frames (seq-filter (function display-graphic-p) (frame-list))))
           (cl-labels ((prepare (frame label)
                         (with-selected-frame frame
                           (+workspace-switch "shared-project" t)
                           (delete-other-windows)
                           (switch-to-buffer (get-buffer-create label))
                           (set-window-buffer (split-window-below)
                                              (get-buffer-create (concat label "-other")))))
                       (toggle (frame)
                         (with-selected-frame frame
                           (with-current-buffer (window-buffer)
                             (workbench/toggle-popup-terminal))
                           (and (one-window-p t)
                                (with-current-buffer (window-buffer)
                                  (not (null (derived-mode-p (quote vterm-mode))))))))
                       (restored (frame label)
                         (with-selected-frame frame
                           (and (= (length (window-list nil (quote no-minibuf))) 2)
                                (get-buffer-window label frame)
                                (get-buffer-window (concat label "-other") frame) t))))
             (let ((a (car frames)) (b (cadr frames)))
               (prepare a "editor A")
               (prepare b "editor B")
               (let ((opened-a (toggle a))
                     (opened-b (toggle b)))
                 (toggle a)
                 (toggle b)
                 (list opened-a opened-b (restored a "editor A") (restored b "editor B"))))))' \
        "(t t t t)"

    assert_true "two clients can inspect different snapshots without replacing one another" \
        '(let* ((frames (seq-filter (function display-graphic-p) (frame-list)))
                (root (getenv "WORKBENCH_TEST_ROOT"))
                (a (car frames)) (b (cadr frames)) first second)
           (cl-labels ((preview (frame path)
                         (with-selected-frame frame
                           (find-file (expand-file-name path root))
                           (workbench/preview-ai-context)
                           (window-buffer)))
                       (has-file (buffer path)
                         (with-current-buffer buffer
                           (equal path (plist-get (plist-get workbench-context--preview-data :editor)
                                                  :path)))))
             (unwind-protect
                 (progn
                   (setq first (preview a "doom/config.el")
                         second (preview b "README.md"))
                   (and (not workbench-context--share)
                        (not (eq first second))
                        (has-file first "doom/config.el")
                        (has-file second "README.md")))
               (dolist (buffer (list first second))
                 (when (buffer-live-p buffer) (kill-buffer buffer))))))'

    assert_true "Trace in one client cannot replace or cancel the other client view" \
        '(let* ((frames (seq-filter (function display-graphic-p) (frame-list)))
                (root (getenv "WORKBENCH_TEST_ROOT"))
                (workbench-trace-program (getenv "WORKBENCH_TEST_LAUNCHER"))
                (a (car frames)) (b (cadr frames)) first second)
           (cl-labels ((trace-in (frame name)
                         (with-selected-frame frame
                           (find-file (expand-file-name "doom/modules/tools/editor-context.el" root))
                           (goto-char 1)
                           (search-forward (concat "(defun " name))
                           (workbench/trace)
                           (current-buffer))))
             (unwind-protect
                 (progn
                   (setq first (trace-in a "workbench-context--selection")
                         second (trace-in b "workbench-context--range"))
                   (and (not (eq first second))
                        (eq first (workbench-trace--buffer a))
                        (eq second (workbench-trace--buffer b))
                        (with-selected-frame a
                          (select-window (get-buffer-window first a))
                          (workbench/trace-quit)
                          (not (buffer-live-p first)))
                        (eq second (workbench-trace--buffer b))
                        (get-buffer-window second b)
                        (equal (buffer-local-value (quote workbench-trace--target) second)
                               "workbench-context--range")))
               (dolist (buffer (list first second))
                 (when (buffer-live-p buffer) (kill-buffer buffer))))))'

    assert_true "Chiasmus restores each client layout and cancels only its own request" \
        '(let* ((frames (seq-filter (function display-graphic-p) (frame-list)))
                (root (getenv "WORKBENCH_TEST_ROOT"))
                (workbench-trace-program (getenv "WORKBENCH_TEST_LAUNCHER"))
                (a (car frames)) (b (cadr frames)) first second)
           (cl-labels ((show (frame)
                         (with-selected-frame frame
                           (find-file (expand-file-name "doom/modules/tools/terminals.el" root))
                           (workbench/toggle-chiasmus)
                           (current-buffer))))
             (unwind-protect
                 (progn
                   (setq first (show a) second (show b))
                   (and (not (eq first second))
                        (with-selected-window (get-buffer-window first a)
                          (workbench/chiasmus-hide)
                          (not (gethash first workbench-async--processes)))
                        (eq second (window-buffer (frame-selected-window b)))
                        (with-selected-window (get-buffer-window second b)
                          (and (workbench-chiasmus--owner-p)
                               (progn (workbench/chiasmus-hide)
                                      (not (gethash second workbench-async--processes)))))))
               (dolist (buffer (list first second))
                 (when (buffer-live-p buffer) (kill-buffer buffer))))))'

    assert_true "only the sharing frame may supply context in a shared workspace" \
        '(let* ((b (seq-find (lambda (frame)
                               (equal (frame-parameter frame (quote name)) "Files test frame"))
                             (frame-list)))
                (a (seq-find (lambda (frame) (and (display-graphic-p frame) (not (eq frame b))))
                             (frame-list)))
                (root (getenv "WORKBENCH_TEST_ROOT")))
           (and a b
                (with-selected-frame b
                  (find-file (expand-file-name "README.md" root))
                  (workbench/toggle-ai-context)
                  (stringp (workbench-context-query workbench/profile)))
                (with-selected-frame a
                  (find-file (expand-file-name "doom/config.el" root))
                  (and (eq (+workspace-current)
                           (workbench-context--scope-workspace workbench-context--share))
                       (eq (workbench-context-query workbench/profile) (quote paused))
                       (string-match-p "AI paused" (format-mode-line mode-line-format)) t))))'

    assert_true "Repos expands after the narrower client closes" \
        '(let* ((b (seq-find (lambda (frame)
                               (equal (frame-parameter frame (quote name)) "Files test frame"))
                             (frame-list)))
                (a (seq-find (lambda (frame) (and (display-graphic-p frame) (not (eq frame b))))
                             (frame-list))))
           (and a b
                (progn
                  (with-selected-frame a
                    (delete-other-windows)
                    (switch-to-buffer "*repos*"))
                  (with-selected-frame b
                    (delete-other-windows)
                    (set-window-buffer (split-window-right -36) (get-buffer "*repos*")))
                  (with-selected-window (frame-selected-window a)
                    (workbench-repos--redraw)
                    (let ((narrow workbench-repos--rendered-width)
                          (deadline (+ (float-time) 2)))
                      (delete-frame b)
                      (while (and (= narrow workbench-repos--rendered-width)
                                  (< (float-time) deadline))
                        (redisplay t)
                        (accept-process-output nil 0.05))
                      (and (> workbench-repos--rendered-width narrow)
                           (not (workbench-repos--needs-resize-p (selected-window)))
                           (equal (workbench-repos--path-at-point)
                                  (getenv "WORKBENCH_TEST_ROOT"))))))))'

    assert_equal "closing the owning frame revokes sharing" \
        '(workbench-context-query workbench/profile)' "disabled"
}
