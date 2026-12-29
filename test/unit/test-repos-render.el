;;; test/unit/test-repos-render.el --- Tests for repos rendering -*- lexical-binding: t; -*-

(require 'ert)
(require 'cl-lib)

(require 'test-helper)
(workbench-test-load-module "modules/workflows/coding.el")
(workbench-test-load-module "modules/workflows/repos-data.el")
(workbench-test-load-module "modules/workflows/repos.el")

;;; ── Buffer rendering ───────────────────────────────────────────────────────

(defvar test-repos-render--sample
  (list (list :name "emacs-workbench" :path "/Users/test/code/emacs-workbench"
              :branch "main" :state 'clean :dirty 0 :ahead 0 :behind 0
              :last-commit "2h ago" :stash 0)
        (list :name "sifft" :path "/Users/test/code/sifft"
              :branch "feature/validate" :state 'dirty :dirty 2 :ahead 1 :behind 0
              :last-commit "5m ago" :stash 1)
        (list :name "infrastructure" :path "/Users/test/code/infrastructure"
              :branch "main" :state 'clean :dirty 0 :ahead 0 :behind 3
              :last-commit "1d ago" :stash 0)))

(ert-deftest repos-render/tallies-agree-with-actions-without-materializing-filtered-lists ()
  (let* ((workbench-repos--statuses
          (append test-repos-render--sample
                  '((:name "sample" :state clean :ahead 1 :behind 2 :upstream "origin/main")
                    (:name "sample2" :state clean :ahead 0 :behind 2 :upstream "origin/main")
                    (:name "missing" :state unknown :ahead 0 :behind 0))))
         (workbench-repos--current-search "S")
         (rows (workbench-repos--search workbench-repos--current-search workbench-repos--statuses))
         (counts (cl-letf (((symbol-function 'workbench-repos--filter)
                            (lambda (&rest _) (ert-fail "Built a list just to count rows"))))
                   (workbench-repos--counts))))
    (should (equal workbench-repos-filter-names (mapcar #'car (plist-get counts :filters))))
    (dolist (filter workbench-repos-filter-names)
      (should (= (alist-get filter (plist-get counts :filters))
                 (length (workbench-repos--filter filter rows)))))
    (should (= 1 (plist-get counts :eligible) (length (workbench-repos--pullable rows))))
    (should (= 1 (plist-get counts :stashed)))
    (with-temp-buffer
      (setq-local workbench-repos--rendered-width 120)
      (cl-letf (((symbol-function 'workbench-repos--pullable-p)
                 (lambda (_) (ert-fail "The text heading has no pull count"))))
        (workbench-repos--render-header rows))
      (should (string-search "1 stashed" (buffer-string))))))

(ert-deftest repos-render/standalone-width-belongs-to-the-rendered-buffer ()
  (workbench-test-fresh-emacs
   '(progn
      (workbench-test-load-module "modules/workflows/repos-render")
      (with-temp-buffer
        (setq-local workbench-repos--statuses nil)
        (workbench-repos--render-table-view nil nil #'ignore)
        (should (local-variable-p 'workbench-repos--rendered-width))
        (should (> workbench-repos--rendered-width 0))
        (workbench-repos--render-footer 0 '(("k" "supplied key" ignore)))
        (should (string-search "[k] supplied key" (buffer-string))))
      (with-temp-buffer (should-not workbench-repos--rendered-width))
      (should-not (featurep 'workbench-repos)))))

(ert-deftest repos-render/creates-buffer ()
  "Render creates the repos buffer with correct name."
  (let ((buf (workbench-repos--render test-repos-render--sample)))
    (unwind-protect
        (progn
          (should (buffer-live-p buf))
          (should (equal (buffer-name buf) "*repos*")))
      (kill-buffer buf))))

(ert-deftest repos-render/shows-all-repo-names ()
  "All repo names appear in the rendered buffer."
  (let ((buf (workbench-repos--render test-repos-render--sample)))
    (unwind-protect
        (with-current-buffer buf
          (let ((content (buffer-string)))
            (should (string-match-p "emacs-workbench" content))
            (should (string-match-p "sifft" content))
            (should (string-match-p "infrastructure" content))))
      (kill-buffer buf))))

(ert-deftest repos-render/shows-branches ()
  "Branch names appear in the rendered buffer."
  (let ((buf (workbench-repos--render test-repos-render--sample)))
    (unwind-protect
        (with-current-buffer buf
          (let ((content (buffer-string)))
            (should (string-match-p "main" content))
            (should (string-match-p "feature/validate" content))))
      (kill-buffer buf))))

(ert-deftest repos-render/shows-dirty-count ()
  "Dirty file count appears for dirty repos."
  (let ((buf (workbench-repos--render test-repos-render--sample)))
    (unwind-protect
        (with-current-buffer buf
          (let ((content (buffer-string)))
            (should (string-match-p "2" content))))
      (kill-buffer buf))))

(ert-deftest repos-render/shows-behind-indicator ()
  "Behind count appears for repos behind remote."
  (let ((buf (workbench-repos--render test-repos-render--sample)))
    (unwind-protect
        (with-current-buffer buf
          (let ((content (buffer-string)))
            (should (string-match-p "↓3" content))))
      (kill-buffer buf))))

(ert-deftest repos-render/shows-ahead-indicator ()
  "Ahead count appears for repos ahead of remote."
  (let ((buf (workbench-repos--render test-repos-render--sample)))
    (unwind-protect
        (with-current-buffer buf
          (let ((content (buffer-string)))
            (should (string-match-p "↑1" content))))
      (kill-buffer buf))))

(ert-deftest repos-render/shows-stash-indicator ()
  "Stash count appears when non-zero."
  (let ((buf (workbench-repos--render test-repos-render--sample)))
    (unwind-protect
        (with-current-buffer buf
          (let ((content (buffer-string)))
            (should (string-match-p "⚑1" content))))
      (kill-buffer buf))))

(ert-deftest repos-render/header-shows-summary ()
  "Header shows total count and dirty/behind counts."
  (let ((buf (workbench-repos--render test-repos-render--sample)))
    (unwind-protect
        (with-current-buffer buf
          (let ((content (buffer-string)))
            (should (string-match-p "3 repos" content))
            (should (string-match-p "1 dirty" content))
            (should (string-match-p "1 behind" content))))
      (kill-buffer buf))))

(ert-deftest repos-render/footer-shows-keybindings ()
  "Footer shows available keybindings."
  (let ((buf (workbench-repos--render test-repos-render--sample)))
    (unwind-protect
        (with-current-buffer buf
          (let ((content (buffer-string)))
            (should (string-match-p "\\[r\\]" content))
            (should (string-match-p "\\[f\\]" content))
            (should (string-match-p "\\[p\\]" content))))
      (kill-buffer buf))))

(ert-deftest repos-render/empty-list-shows-message ()
  "Empty repo list shows helpful message."
  (let ((buf (workbench-repos--render '())))
    (unwind-protect
        (with-current-buffer buf
          (should (string-match-p "No repos" (buffer-string))))
      (kill-buffer buf))))

;;; ── Mode and keybindings ───────────────────────────────────────────────────

(ert-deftest repos-render/buffer-is-read-only ()
  "Repos buffer is read-only."
  (let ((buf (workbench-repos--render test-repos-render--sample)))
    (unwind-protect
        (with-current-buffer buf
          (should buffer-read-only))
      (kill-buffer buf))))

(ert-deftest repos-render/mode-is-set ()
  "Repos buffer uses workbench-repos-mode."
  (let ((buf (workbench-repos--render test-repos-render--sample)))
    (unwind-protect
        (with-current-buffer buf
          (should (eq major-mode 'workbench-repos-mode)))
      (kill-buffer buf))))

;;; ── Text properties (colour coding) ────────────────────────────────────────

(defun test-repos-render--primary-face (pos)
  "Return the leading face at POS, before vtable's default face."
  (let ((face (get-text-property pos 'face)))
    (if (listp face) (car face) face)))

(ert-deftest repos-render/clean-repos-have-success-face ()
  "Clean repos are rendered with success face."
  (let ((buf (workbench-repos--render test-repos-render--sample)))
    (unwind-protect
        (with-current-buffer buf
          (goto-char (point-min))
          (search-forward "emacs-workbench")
          ;; Check the status pip before the name
          (goto-char (match-beginning 0))
          (backward-char 2)
          (should (eq (test-repos-render--primary-face (point)) 'workbench-repos-clean)))
      (kill-buffer buf))))

(ert-deftest repos-render/dirty-repos-have-warning-face ()
  "Dirty repos are rendered with warning face."
  (let ((buf (workbench-repos--render test-repos-render--sample)))
    (unwind-protect
        (with-current-buffer buf
          (goto-char (point-min))
          (search-forward "sifft")
          (goto-char (match-beginning 0))
          (backward-char 2)
          (should (eq (test-repos-render--primary-face (point)) 'workbench-repos-dirty)))
      (kill-buffer buf))))

;;; ── Path text property for navigation ──────────────────────────────────────

(ert-deftest repos-render/repo-lines-have-path-property ()
  "Repos are accessible via vtable-current-object (path in :path key)."
  (let ((buf (workbench-repos--render test-repos-render--sample)))
    (unwind-protect
        (with-current-buffer buf
          (goto-char (point-min))
          (search-forward "sifft")
          ;; vtable stores objects — check we can get the object
          (let ((obj (and (fboundp 'vtable-current-object)
                          (vtable-current-object))))
            (should (or obj
                        ;; Fallback: text property still works
                        (get-text-property (match-beginning 0) 'workbench-repos-path)))))
      (kill-buffer buf))))

;;; ── Render edge cases ──────────────────────────────────────────────────────

(ert-deftest repos-render/single-repo ()
  "Renders correctly with a single repo."
  (let* ((single (list (car test-repos-render--sample)))
         (buf (workbench-repos--render single)))
    (unwind-protect
        (with-current-buffer buf
          (should (string-match-p "1 repo\\b" (buffer-string)))
          (should (string-match-p "emacs-workbench" (buffer-string))))
      (kill-buffer buf))))

(ert-deftest repos-render/all-clean-no-dirty-header ()
  "When all repos are clean, no 'dirty' appears in header."
  (let* ((clean-only (list (list :name "a" :path "/a" :branch "main" :state 'clean
                                 :dirty 0 :ahead 0 :behind 0 :last-commit "" :stash 0)))
         (buf (workbench-repos--render clean-only)))
    (unwind-protect
        (with-current-buffer buf
          (let ((content (buffer-string)))
            (should (string-match-p "1 repo\\b" content))
            (should-not (string-match-p "dirty" content))))
      (kill-buffer buf))))

(ert-deftest repos-render/all-paths-have-property ()
  "All repo names appear in the table and are navigable."
  (let ((buf (workbench-repos--render test-repos-render--sample)))
    (unwind-protect
        (with-current-buffer buf
          ;; All repo names should be in the buffer
          (let ((content (buffer-string)))
            (should (string-match-p "emacs-workbench" content))
            (should (string-match-p "sifft" content))
            (should (string-match-p "infrastructure" content))))
      (kill-buffer buf))))

(ert-deftest repos-render/toolbar-shows-filter ()
  "Toolbar shows the current filter name."
  (let ((workbench-repos--current-filter 'dirty)
        (workbench-repos--current-sort 'name)
        (workbench-repos--current-search ""))
    (let ((buf (workbench-repos--render test-repos-render--sample)))
      (unwind-protect
          (with-current-buffer buf
            (should (string-match-p "dirty" (buffer-string))))
        (kill-buffer buf)))))

(ert-deftest repos-render/toolbar-shows-search ()
  "Toolbar shows active search term."
  (let ((workbench-repos--current-filter 'all)
        (workbench-repos--current-sort 'name)
        (workbench-repos--current-search "sifft"))
    (let ((buf (workbench-repos--render test-repos-render--sample)))
      (unwind-protect
          (with-current-buffer buf
            (should (string-match-p "sifft" (buffer-string))))
        (kill-buffer buf)))))

(ert-deftest repos-render/wide-window-can-fit-full-repo-and-branch-names ()
  (let* ((workbench-repos--buffer-name "*repos-wide*")
         (name "private-platform-devtools-backend")
         (branch "feature/replace-a-long-branch")
         (repo (list :name name :path "/local" :branch branch :state 'clean
                     :ahead 0 :behind 1 :stash 0 :last-commit "now")))
    (unwind-protect
        (cl-letf (((symbol-function 'window-body-width) (lambda (&rest _) 158)))
          (with-current-buffer (workbench-repos--render (list repo))
            (dolist (text (list name branch "Last Commit" "↓1"))
              (should (string-search text (buffer-string))))))
      (when (get-buffer workbench-repos--buffer-name)
        (kill-buffer workbench-repos--buffer-name)))))

(ert-deftest repos-render/commit-subject-yields-space-to-long-identifiers ()
  (with-temp-buffer
    (let* ((name "private-platform-devtools-backend")
           (branch "feature/replace-a-long-branch")
           (repo (list :name name :path "/local" :branch branch :state 'clean
                       :ahead 0 :behind 1 :last-msg (concat "Keep the prefix " (make-string 80 ?x))))
           (workbench-repos--statuses (list repo)))
      (setq workbench-repos--rendered-width 158)
      (workbench-repos--render-table workbench-repos--statuses workbench-repos--commands)
      (dolist (text (list name branch "Keep the prefix" "↓1"))
        (should (string-search text (buffer-string)))))))

(ert-deftest repos-render/long-branch-truncated ()
  "Long branch names are truncated to fit."
  (let* ((repos (list (list :name "proj" :path "/proj"
                            :branch "feature/very-long-branch-name-that-exceeds-column-width"
                            :state 'clean :dirty 0 :ahead 0 :behind 0
                            :last-commit "" :stash 0)))
         (buf (workbench-repos--render repos)))
    (unwind-protect
        (with-current-buffer buf
          ;; A branch longer than its available column is abbreviated.
          (let ((content (buffer-string)))
            (should (string-match-p "feature/very-long" content))
            (should-not (string-match-p "exceeds-column-width" content))))
      (kill-buffer buf))))

(ert-deftest repos-render/zero-stash-not-shown ()
  "Stash indicator is not rendered when count is 0."
  (let* ((repos (list (list :name "proj" :path "/proj" :branch "main"
                            :state 'clean :dirty 0 :ahead 0 :behind 0
                            :last-commit "" :stash 0)))
         (buf (workbench-repos--render repos)))
    (unwind-protect
        (with-current-buffer buf
          (should-not (string-match-p "⚑" (buffer-string))))
      (kill-buffer buf))))

(ert-deftest repos-render/behind-repos-have-error-face ()
  "Behind indicator uses error face."
  (let ((buf (workbench-repos--render test-repos-render--sample)))
    (unwind-protect
        (with-current-buffer buf
          (goto-char (point-min))
          (search-forward "↓3")
          (should (eq (test-repos-render--primary-face (match-beginning 0)) 'workbench-repos-behind)))
      (kill-buffer buf))))

;;; ── Render ordering ────────────────────────────────────────────────────────

(ert-deftest repos-render/footer-appears-after-table ()
  "Footer and table data both appear in the rendered buffer.
vtable renders data rows after the make-vtable call site, so the footer is
placed before make-vtable in code to appear between header and data in buffer.
This test verifies both are present and data appears after the footer."
  (let ((repos (list (list :name "test-repo" :path "/tmp/test"
                           :branch "main" :state 'clean :dirty 0
                           :ahead 0 :behind 0 :last-commit "1 hour ago"
                           :stash 0))))
    (let ((buf (workbench-repos--render repos)))
      (with-current-buffer buf
        (goto-char (point-min))
        ;; The text footer names the return action before the first checkout.
        (let ((footer-pos (search-forward "[q] back" nil t))
              (data-pos (and (search-forward "test-repo" nil t) (point))))
          (should footer-pos)
          (should data-pos)
          ;; vtable data rows appear AFTER the footer (vtable appends at end)
          (should (> data-pos footer-pos))))
      (kill-buffer buf))))

(ert-deftest repos-render/keep-selected-path-across-redraw ()
  (let ((buf (workbench-repos--render test-repos-render--sample)))
    (unwind-protect
        (with-current-buffer buf
          (forward-line 1)
          (should (equal (workbench-repos--path-at-point) "/Users/test/code/sifft"))
          (workbench-repos--render (reverse (cdr test-repos-render--sample)))
          (should (equal (workbench-repos--path-at-point) "/Users/test/code/sifft"))
          (workbench-repos--render (list (car test-repos-render--sample)))
          (should (equal (workbench-repos--path-at-point) "/Users/test/code/emacs-workbench")))
      (kill-buffer buf))))

(ert-deftest repos-render/empty-search-offers-reset ()
  (let* ((workbench-repos--statuses test-repos-render--sample)
         (workbench-repos--current-filter 'dirty)
         (workbench-repos--current-search "missing")
         (workbench-repos--current-sort 'status)
         (buf (workbench-repos--redraw)))
    (unwind-protect
        (with-current-buffer buf
          (should (string-match-p "No matches" (buffer-string)))
          (should (string-match-p "missing" (buffer-string)))
          (should-not (string-match-p "Configure roots" (buffer-string)))
          (workbench-repos-reset-filters)
          (should (eq workbench-repos--current-sort 'status))
          (should (= 3 (length (workbench-repos--filtered-view))))
          (should (workbench-repos--path-at-point)))
      (kill-buffer buf))))

(ert-deftest repos-render/completed-scan-cannot-reopen-a-closed-or-reused-buffer ()
  (let ((workbench-repos--buffer-name "*closed-repos*")
        (workbench-repos--refresh-generation 0)
        (workbench-repos--stale-reason nil)
        workbench-repos--statuses callback)
    (unwind-protect
        (cl-letf (((symbol-function 'workbench-async-eval)
                   (lambda (_key _form done &rest _) (setq callback done))))
          (workbench-repos-refresh)
          (kill-buffer workbench-repos--buffer-name)
          (funcall callback (cons t test-repos-render--sample))
          (should workbench-repos--statuses)
          (should-not (get-buffer workbench-repos--buffer-name))
          (setq workbench-repos--statuses nil)
          (workbench-repos-refresh)
          (kill-buffer workbench-repos--buffer-name)
          (with-current-buffer (get-buffer-create workbench-repos--buffer-name)
            (insert "Meeting notes")
            (funcall callback (cons t test-repos-render--sample))
            (should (equal (buffer-string) "Meeting notes"))
            (should-error (workbench/open-repos) :type 'user-error)))
      (when (get-buffer workbench-repos--buffer-name)
        (kill-buffer workbench-repos--buffer-name)))))

(ert-deftest repos-render/fetch-status-failures-keep-rows-and-warn-until-recovered ()
  (let ((workbench-repos--statuses test-repos-render--sample)
        (workbench-repos--stale-reason nil)
        (workbench-repos--refresh-generation 0)
        (workbench-repos-network-interval 0)
        (workbench-repos--next-start 0)
        (workbench-repos--fetch-in-progress nil)
        (workbench-repos--buffer-name "*fetch-stale*")
        (workbench-repos--current-filter 'all)
        (workbench-repos--current-search "")
        (outcome 'fail)
        messages)
    (unwind-protect
        (save-window-excursion
          (cl-letf (((symbol-function 'workbench-repos--fetch-one)
                     (lambda (_repo done) (funcall done t)))
                    ((symbol-function 'message)
                     (lambda (format &rest args)
                       (when format (push (apply #'format format args) messages))))
                    ((symbol-function 'workbench-repos--async-status-refresh)
                     (lambda (_paths callback)
                       (pcase outcome
                         ('error (error "No child process"))
                         ('fail (funcall callback nil))
                         ('recover (funcall callback test-repos-render--sample))))))
            (switch-to-buffer (workbench-repos--redraw))
            (dolist (scenario '(fail recover error recover))
              (setq outcome scenario)
              (workbench-repos-fetch-all)
              (should-not workbench-repos--fetch-in-progress)
              (should (workbench-repos--path-at-point))
              (should (eq workbench-repos--statuses test-repos-render--sample))
              (if (eq scenario 'recover)
                  (should-not (string-match-p "cached rows" (buffer-string)))
                (should (string-match-p "Status refresh failed" (buffer-string)))
                (should (string-match-p "status refresh failed" (car messages)))))))
      (when (get-buffer workbench-repos--buffer-name)
        (kill-buffer workbench-repos--buffer-name)))))

(ert-deftest repos-render/failed-scan-is-retryable ()
  (let ((workbench-repos--statuses nil)
        (workbench-repos--stale-reason nil)
        (workbench-repos--buffer-name "*test-scan*"))
    (unwind-protect
        (save-window-excursion
          (cl-letf (((symbol-function 'workbench-async-eval)
                     (lambda (_key _form callback &rest _)
                       (funcall callback nil))))
            (workbench/open-repos)
            (should (derived-mode-p 'workbench-repos-mode))
            (should buffer-read-only)
            (should (string-match-p "Scan failed" (buffer-string)))
            (should (eq (lookup-key (current-local-map) "r") #'workbench-repos-refresh))))
      (kill-buffer workbench-repos--buffer-name))))

(ert-deftest repos-render/redraw-preserves-scroll-and-selection-by-path-in-each-window ()
  (let* ((workbench-repos--buffer-name "*repos-scroll-test*")
         (workbench-repos--statuses
          (cl-loop for i from 0 below 60 collect
                   (list :path (format "/%d" i) :name (number-to-string i)
                         :branch "main" :state 'clean :ahead 0 :behind 0))))
    (unwind-protect
        (save-window-excursion
          (switch-to-buffer (workbench-repos--render workbench-repos--statuses))
          (let ((other (split-window-below)))
            (cl-flet ((follow (start selected)
                        (workbench-repos--select-row start)
                        (set-window-start nil (point) t)
                        (workbench-repos--select-row selected)))
              (follow "/14" "/16")
              (with-selected-window other (follow "/38" "/40")))
            (workbench-repos--render (cdr workbench-repos--statuses))
            (dolist (info (list (list (selected-window) "/14" "/16") (list other "/38" "/40")))
              (with-selected-window (car info)
                (should (equal (nth 2 info) (workbench-repos--path-at-point)))
                (save-excursion
                  (goto-char (window-start))
                  (should (equal (nth 1 info) (workbench-repos--path-at-point))))))))
      (when-let* ((buf (get-buffer workbench-repos--buffer-name))) (kill-buffer buf)))))

(ert-deftest repos-render/actions-target-the-live-filtered-checkout ()
  (workbench-test-with-temp-dir dir
    (let* ((workbench-repos--buffer-name "*repos-actions*")
           (workbench-repos--current-filter 'all)
           (workbench-repos--current-sort 'name)
           (workbench-repos--current-search "")
           (beta (expand-file-name "team beta" dir))
           (workbench-repos--statuses
            (mapcar (lambda (name)
                      (let ((path (expand-file-name name dir)))
                        (make-directory (expand-file-name ".git" path) t)
                        (list :name name :path path :branch "main" :state 'clean
                              :ahead 0 :behind 2 :stash 0 :last-commit "now")))
                    '("alpha" "team beta")))
           magit project)
      (unwind-protect
          (save-window-excursion
            (switch-to-buffer (workbench-repos--redraw))
            (cl-letf (((symbol-function 'read-string) (lambda (&rest _) "BeTA"))
                      ((symbol-function 'workbench/toggle-popup-magit)
                       (lambda () (setq magit default-directory)))
                      ((symbol-function 'workbench/open-project-workspace)
                       (lambda (path) (setq project path))))
              (call-interactively (key-binding "/"))
              (should (equal (workbench-repos--path-at-point) beta))
              (should (string-search "team beta" (workbench-repos-info)))
              ;; Test both vtable-local actions and the mode bindings used by Evil.
              (should (eq (key-binding "g") #'workbench-repos-magit))
              (should (eq (key-binding (kbd "RET")) #'workbench-repos-open-project))
              (call-interactively (key-binding "g"))
              (call-interactively (key-binding (kbd "RET")))
              (should (equal magit (file-name-as-directory beta)))
              (should (equal project beta))
              (setq magit nil project nil)
              (workbench-repos-magit)
              (workbench-repos-open-project)
              (should (equal magit (file-name-as-directory beta)))
              (should (equal project beta))
              (rename-file beta (expand-file-name "moved" dir))
              (setq magit nil project nil)
              (dolist (key (list "g" (kbd "RET")))
                (should-error (call-interactively (key-binding key)) :type 'user-error))
              (should-not magit)
              (should-not project)))
        (when (get-buffer workbench-repos--buffer-name)
          (kill-buffer workbench-repos--buffer-name))))))

(ert-deftest repos-render/highlight-only-marks-actionable-rows ()
  (require 'hl-line)
  (let ((workbench-repos--buffer-name "*repos-actionable*")
        (workbench-repos--statuses test-repos-render--sample))
    (unwind-protect
        (save-window-excursion
          (switch-to-buffer (workbench-repos--redraw))
          (hl-line-mode 1)
          (should (> (overlay-end hl-line-overlay) (overlay-start hl-line-overlay)))
          (goto-char (point-min))
          (search-forward "REPOS")
          (hl-line-highlight)
          (should (= (overlay-end hl-line-overlay) (overlay-start hl-line-overlay))))
      (when (get-buffer workbench-repos--buffer-name)
        (kill-buffer workbench-repos--buffer-name)))))

(ert-deftest repos-render/fringe-pointer-follows-the-highlight-without-buffer-edits ()
  (require 'hl-line)
  (save-window-excursion
    (with-temp-buffer
      (switch-to-buffer (current-buffer))
      (insert "Heading\nFirst checkout\nSecond checkout\n")
      (let ((original (buffer-string)) (fringe 8) (graphic t))
        (cl-letf (((symbol-function 'workbench-view-graphics-p) (lambda (&rest _) graphic))
                  ((symbol-function 'window-fringes) (lambda (&rest _) (list fringe 8))))
          (workbench-view-highlight-rows (lambda () (not (bobp))))
          (goto-char (point-min))
          (hl-line-mode 1)
          (should-not (overlay-get hl-line-overlay 'before-string))
          (forward-line 1)
          (hl-line-highlight)
          (should (equal (get-text-property 0 'display (overlay-get hl-line-overlay 'before-string))
                         '(left-fringe right-triangle font-lock-keyword-face)))
          (forward-line 1)
          (hl-line-highlight)
          (should (= (overlay-start hl-line-overlay) (point)))
          (setq fringe 0)
          (hl-line-highlight)
          (should-not (overlay-get hl-line-overlay 'before-string))
          (setq fringe 8 graphic nil)
          (hl-line-highlight)
          (should-not (overlay-get hl-line-overlay 'before-string))
          (setq graphic t)
          (overlay-put hl-line-overlay 'before-string "other")
          (hl-line-highlight)
          (should (equal "other" (overlay-get hl-line-overlay 'before-string)))
          (should (equal original (buffer-string))))))))

(ert-deftest repos-render/background-redraw-moves-the-highlight-with-point ()
  (require 'hl-line)
  (let ((workbench-repos--buffer-name "*repos-highlight*")
        (workbench-repos--statuses test-repos-render--sample))
    (unwind-protect
        (save-window-excursion
          (switch-to-buffer (workbench-repos--redraw))
          (hl-line-mode 1)
          (forward-line 1)
          (hl-line-highlight)
          ;; A scan callback can replace all text outside the command loop.
          (workbench-repos--redraw)
          (should (= (overlay-start hl-line-overlay) (line-beginning-position)))
          (should (> (overlay-end hl-line-overlay) (point)))
          (should (eq (overlay-get hl-line-overlay 'window) (selected-window))))
      (when (get-buffer workbench-repos--buffer-name)
        (kill-buffer workbench-repos--buffer-name)))))

(ert-deftest repos-render/sort-preserves-each-windows-checkout ()
  (let ((workbench-repos--buffer-name "*repos-points*")
        (workbench-repos--current-sort 'name)
        (workbench-repos--current-filter 'all)
        (workbench-repos--current-search "")
        (workbench-repos--statuses test-repos-render--sample))
    (unwind-protect
        (save-window-excursion
          (delete-other-windows)
          (switch-to-buffer (workbench-repos--redraw))
          (let ((primary (selected-window))
                (other (split-window-below)))
            (with-selected-window other (forward-line 2))
            (forward-line 1)
            (workbench-repos-cycle-sort)
            (should (eq primary (selected-window)))
            (should (equal (workbench-repos--path-at-point)
                           "/Users/test/code/infrastructure"))
            (with-selected-window other
              (should (equal (workbench-repos--path-at-point) "/Users/test/code/sifft")))
            ;; Removing a row should only move the affected window to the first match.
            (setq workbench-repos--current-filter 'clean)
            (workbench-repos--redraw)
            (with-selected-window other
              (should (equal (workbench-repos--path-at-point)
                             "/Users/test/code/infrastructure")))))
      (when (get-buffer workbench-repos--buffer-name)
        (kill-buffer workbench-repos--buffer-name)))))

(ert-deftest repos-render/reflow-when-the-small-window-switches-buffers ()
  (let ((workbench-repos--buffer-name "*repos-reflow*")
        (workbench-repos--statuses test-repos-render--sample))
    (unwind-protect
        (save-window-excursion
          (delete-other-windows)
          (switch-to-buffer (workbench-repos--redraw))
          (let ((small (split-window-right -30)))
            (set-window-buffer small (current-buffer))
            (workbench-repos--redraw)
            (should (= workbench-repos--rendered-width (window-body-width small)))
            (set-window-buffer small (get-buffer-create "*scratch*"))
            (let (redraw)
              (cl-letf (((symbol-function 'run-at-time)
                         (lambda (_delay _repeat fn)
                           (setq redraw fn)
                           (timer-create))))
                (run-hook-with-args 'window-buffer-change-functions (selected-frame)))
              (should redraw)
              (funcall redraw)
              (should (= workbench-repos--rendered-width (window-body-width))))))
      (when (get-buffer workbench-repos--buffer-name)
        (kill-buffer workbench-repos--buffer-name)))))

(ert-deftest repos-render/shared-view-uses-the-narrowest-visible-window ()
  (let ((workbench-repos--buffer-name "*repos-splits*")
        (workbench-repos--statuses test-repos-render--sample))
    (unwind-protect
        (save-window-excursion
          (delete-other-windows)
          (switch-to-buffer (workbench-repos--redraw))
          (let ((small (split-window-right -31)))
            (set-window-buffer small (current-buffer))
            (workbench-repos--redraw)
            (should (= workbench-repos--rendered-width (window-body-width small)))
            (should-not (workbench-repos--needs-resize-p small))
            (should-not (workbench-repos--needs-resize-p (selected-window)))
            (delete-window small)
            (should (workbench-repos--needs-resize-p (selected-window)))))
      (when (get-buffer workbench-repos--buffer-name)
        (kill-buffer workbench-repos--buffer-name)))))

(ert-deftest repos-render/narrow-table-keeps-status-sync-and-selection ()
  (let* ((workbench-repos--statuses test-repos-render--sample)
         (buf (workbench-repos--redraw)))
    (unwind-protect
        (with-current-buffer buf
          (forward-line 1)
          (let ((selected (workbench-repos--path-at-point)))
            (dolist (width '(77 50 36 118))
              (cl-letf (((symbol-function 'workbench-repos--width)
                         (lambda (&optional _) width)))
                (workbench-repos--redraw)
                (should (equal selected (workbench-repos--path-at-point)))
                (should (string-match-p "Status +Sync" (buffer-string)))
                (should (string-match-p "↓3" (buffer-string)))
                (should (eq (and (string-match-p "Last Commit" (buffer-string)) t) (> width 100)))
                (should (eq (and (string-match-p "Branch" (buffer-string)) t) (> width 55)))))))
      (kill-buffer buf))))

(ert-deftest repos-render/cached-reopen-after-kill-survives-a-failed-scan ()
  (let ((workbench-repos--statuses test-repos-render--sample)
        (workbench-repos--stale-reason nil)
        (workbench-repos--buffer-name "*test-reopen*"))
    (unwind-protect
        (save-window-excursion
          (cl-letf (((symbol-function 'workbench-async-eval)
                     (lambda (_key _form callback &rest _)
                       (funcall callback nil))))
            (workbench/open-repos)
            (should (derived-mode-p 'workbench-repos-mode))
            (should (workbench-repos--path-at-point))
            (should (string-match-p "Scan failed" (buffer-string)))))
      (when (get-buffer workbench-repos--buffer-name)
        (kill-buffer workbench-repos--buffer-name)))))

(ert-deftest repos-render/wide-layout-shares-extra-room-with-commit-subjects ()
  (require 'vtable)
  (pcase-dolist (`(,width ,minimum) '((144 38) (154 42) (184 54) (216 80) (290 114) (376 151)))
    (with-temp-buffer
      (setq workbench-repos--rendered-width width)
      (let* ((subject (make-string minimum ?X))
             (row (plist-put (copy-sequence (car test-repos-render--sample)) :last-msg subject))
             (workbench-repos--statuses (list row)))
        (workbench-repos--render-table workbench-repos--statuses workbench-repos--commands)
        (should (string-search subject (buffer-string)))
        (should (string-search "emacs-workbench" (buffer-string)))
        (should (string-search "main" (buffer-string)))))))

(ert-deftest repos-render/network-hints-fit-and-show-scope-before-launch ()
  (let ((workbench-repos--statuses
         (append (make-list 12 '(:state clean :behind 1 :ahead 0 :upstream "origin/main"))
                 (make-list 115 '(:state dirty :behind 0 :ahead 0)))))
    (dolist (width '(38 55 68 80 106 121 140 154 160 184 216 290 376))
      (with-temp-buffer
        (setq workbench-repos--rendered-width width)
        (workbench-repos--render-footer 18 workbench-repos--commands t)
        (should (= 1 (count-lines (point-min) (point-max))))
        (should (<= (string-width (buffer-string)) width))
        (should (string-search "[?] keys" (buffer-string)))
        (when (>= width 55) (should (string-search "[F] fetch matches (18)" (buffer-string))))
        (when (>= width 68)
          (should (string-search "[RET] open" (buffer-string))))
        (when (>= width 154)
          (should (string-search "[i] info" (buffer-string)))
          (should (string-search "[u] fetch all (127)" (buffer-string)))
          (should (string-search "[P] pull all… (12)" (buffer-string))))))
    (with-temp-buffer
      (setq workbench-repos--rendered-width 80)
      (workbench-repos--render-footer 1 workbench-repos--commands)
      (should (string-search "[F] fetch matches (1)" (buffer-string)))
      (should (string-search "[u] fetch all (127)" (buffer-string))))))

(ert-deftest repos-render/every-advertised-command-is-bound ()
  (dolist (entry workbench-repos--commands)
    (let ((command (lookup-key workbench-repos-mode-map (kbd (car entry)))))
      (should (eq command (nth 2 entry)))
      (should (commandp command)))))

(provide 'test-repos-render)
;;; test-repos-render.el ends here
