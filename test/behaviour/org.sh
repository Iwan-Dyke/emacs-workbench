# shellcheck shell=bash
# Sourced by test/run-behaviour-tests.sh in the disposable test environment.

test_org_integration() {
    info "── Org Integration ──"

    # org-directory should be set
    assert_equal "org-directory is ~/org/" \
        'org-directory' \
        '"~/org/"'

    assert_equal "Org-roam indexes and finds the fixture note" \
        '(progn
           (require (quote org-roam))
           (org-roam-db-sync)
           (let ((node (org-roam-node-from-id "workbench-behaviour-test")))
             (when node (org-roam-node-title node))))' \
        '"Workbench behaviour test"'

    assert_true "Org-roam retains the same decision ID when a source disappears" \
        '(let* ((workbench-org-adr-scan-root (expand-file-name "~/decisions"))
                (source (expand-file-name "sample/design_decisions/001-editor.md"
                                          workbench-org-adr-scan-root))
                (id "sample/001-editor"))
           (make-directory (file-name-directory source) t)
           (with-temp-file source (insert "# Preserve editor splits\n"))
           (workbench-org/discover-adrs)
           (when (org-roam-node-from-id id)
             (rename-file source (concat source ".archived"))
             (workbench-org/discover-adrs)
             (let ((node (org-roam-node-from-id id)))
               (and node (not (null (member "STALE" (org-roam-node-tags node))))))))'

    assert_true "weeknote opens in an existing directory on first use" \
        '(save-window-excursion
           (let ((buf (workbench-org/open-weeknote)))
             (unwind-protect
                 (with-current-buffer buf
                   (and (derived-mode-p (quote org-mode))
                        (file-directory-p (file-name-directory buffer-file-name))))
               (kill-buffer buf))))'

    assert_true "SPC w t reuses the ISO weeknote workspace and SPC w h returns home" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (let ((before (+workspace-current-name)))
             (unwind-protect
                 (progn
                   (workbench/open-home)
                   (set-buffer (window-buffer))
                   (call-interactively (key-binding (kbd "SPC w t")))
                   (let ((note (window-buffer)))
                     (and (equal (+workspace-current-name) "weeknote")
                          (equal (file-name-nondirectory (buffer-file-name note))
                                 (format-time-string "%G-W%V.org"))
                          (progn
                            (set-buffer note)
                            (call-interactively (key-binding (kbd "SPC w h")))
                            (equal (+workspace-current-name) +workspaces-main))
                          (progn (workbench/open-weeknote-workspace) (eq note (window-buffer))))))
               (+workspace-switch before))))'

    # Custom agenda commands should be registered
    assert_not_nil "custom agenda commands exist" \
        '(bound-and-true-p org-agenda-custom-commands)'

    # The jira.org file path should be configured
    assert_not_nil "jira.org file path is set" \
        '(workbench-org--jira-file)'

    assert_true "Jira sync preserves edits in a live Org buffer" \
        '(let* ((workbench-org--jira-file (expand-file-name "~/org/test-export.org"))
                (workbench-jira--cache nil)
                (workbench-jira--cache-time nil)
                (workbench-jira-after-refresh-hook (list (quote workbench-org/sync-jira)))
                (buf nil))
           (unwind-protect
               (progn
                 (workbench-jira-merge-cache (quote (:tickets nil)))
                 (setq buf (find-file-noselect workbench-org--jira-file))
                 (with-current-buffer buf
                   (goto-char (point-max))
                   (insert "private draft")
                   (workbench-jira-merge-cache
                    (quote (:tickets ((:key "WB-9" :summary "Demo")))))
                   (and (buffer-modified-p)
                        (string-suffix-p "private draft" (buffer-string)))))
             (when (buffer-live-p buf)
               (with-current-buffer buf (set-buffer-modified-p nil))
               (kill-buffer buf))
             (when (file-exists-p workbench-org--jira-file)
               (delete-file workbench-org--jira-file))))'

    # Keep a real lock in a second Emacs while the Doom server attempts a refresh.
    local lock_check="Jira sync honours a lock held by a second Emacs process"
    if TEST_SOCKET="$SOCKET" timeout 12 emacs -Q --batch --eval '
        (let ((file (expand-file-name "~/org/locked.org"))
              (create-lockfiles t))
          (with-temp-file file)
          (unwind-protect
              (progn
                (lock-file file)
                (with-temp-buffer
                  (unless
                      (and (eq 0 (call-process
                                  "emacsclient" nil t nil "--socket-name" (getenv "TEST_SOCKET")
                                  "--eval" "(let ((workbench-org--jira-file (expand-file-name \"~/org/locked.org\")))
                                              (and (stringp (file-locked-p workbench-org--jira-file))
                                                   (eq (workbench-org--write-jira-file nil) (quote edited))))"))
                           (equal (string-trim (buffer-string)) "t")
                           (eq t (file-locked-p file))
                           (zerop (file-attribute-size (file-attributes file))))
                    (error "Locked export changed or server response was %S" (buffer-string)))))
            (unlock-file file)
            (delete-file file)))'; then
        pass "$lock_check"
    else
        fail "$lock_check"
    fi

    # Capture templates should be defined
    assert_not_nil "org-capture-templates defined" \
        '(bound-and-true-p org-capture-templates)'
}

test_org_agenda_live() {
    info "── Org Agenda Live ──"

    # SPC n a opens agenda
    local agenda_result
    eval_or_fail "open org agenda" '
      (with-selected-frame (seq-find #'"'"'display-graphic-p (frame-list))
        (condition-case err
          (progn (workbench-org/open-agenda) "ok")
          (error (format "ERROR: %S" err))))' agenda_result || return

    if [[ "$agenda_result" == '"ok"' ]]; then
        pass "org agenda opens"
    else
        fail "org agenda opens (got: $agenda_result)"
        return
    fi

    sleep 1

    # Agenda buffer exists
    assert_not_nil "org-agenda buffer exists" \
        '(seq-some (lambda (buf)
           (with-current-buffer buf
             (derived-mode-p (quote org-agenda-mode))))
           (buffer-list))'

    assert_true "Agenda keeps pane navigation alongside item and save shortcuts" \
        '(with-current-buffer "*Org Agenda*"
           (and (eq (key-binding (kbd "C-j")) (quote evil-window-down))
                (eq (key-binding (kbd "C-k")) (quote evil-window-up))
                (eq (key-binding (kbd "g j")) (quote org-agenda-next-item))
                (eq (key-binding (kbd "g k")) (quote org-agenda-previous-item))
                (eq (key-binding (kbd "C-x ?")) (quote workbench/find-action))
                (eq (workbench-action-command
                     (cdr (assoc "Save all Org buffers" (workbench-actions--choices))))
                    (quote org-save-all-org-buffers))))'

    assert_true "custom Jira export and stale agenda agree on which ticket needs attention" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (save-window-excursion
             (let* ((workbench-jira-stale-days 6)
                    (workbench-jira-status-wip "Building")
                    (workbench-org--jira-file (expand-file-name "~/org/building.org"))
                    (org-agenda-custom-commands (workbench-org--agenda-commands))
                    (org-agenda-buffer-name "*Test custom agenda*"))
               (workbench-org--write-jira-file
                (list (list :key "WB-70" :summary "Review queue" :updated "2020-01-01")
                      (list :key "WB-71" :summary "Recent update"
                            :updated (format-time-string "%Y-%m-%d %H:%M:%S"))))
               (org-agenda nil "s")
               (with-current-buffer org-agenda-buffer-name
                 (and (string-search "over 6 days" (buffer-string))
                      (string-search "WB-70" (buffer-string))
                      (not (string-search "WB-71" (buffer-string))))))))'
}
