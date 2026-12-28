;;; test-delivery.el --- Team delivery invariants -*- lexical-binding: t; -*-

(require 'ert)
(require 'cl-lib)
(require 'test-helper)
(workbench-test-load-module "modules/tools/jira")
(workbench-test-load-module "modules/tools/canvas-draw")
(workbench-test-load-module "modules/workflows/repos-data")
(workbench-test-load-module "modules/workflows/command-centre")
(load (expand-file-name "test/fixtures/delivery-plan.el" workbench-test-root) nil t)

(defmacro test-delivery--work (&rest body)
  "Run BODY in a private work scope without a real Jira identity."
  (declare (indent 0))
  `(workbench-test-with-temp-dir root
     (let ((workbench/profile "work")
           (workbench/command-centre-view 'delivery)
           (workbench-jira-project "WB")
           (workbench-jira-team-id "team")
           (workbench-jira-user "test@example.invalid")
           (workbench-jira-status-wip "In Progress")
           (workbench-jira-status-next "Next")
           (workbench-jira-status-backlog "Backlog")
           (workbench-jira-status-done "Done")
           (workbench-delivery-state-directory root)
           (workbench-delivery-default-limit 1)
           (workbench-delivery-fields nil)
           (workbench-cc--data nil))
       ,@body)))

(defun test-delivery--read (text)
  (json-parse-string text :object-type 'hash-table :array-type 'array :null-object nil))

(defun test-delivery--snapshot (&rest entries)
  "Return a complete synthetic response with optional overriding ENTRIES."
  (append entries (list :wip nil :backlog nil :next nil :done nil :due nil :recent nil
                        :yesterday nil :assigned nil :board-wip-count 0 :tickets nil :checked (float-time))))

(ert-deftest delivery/identities-survive-collisions-and-rename ()
  (test-delivery--work
    (let* ((p (workbench-test-delivery-plan))
           (other (workbench-delivery--change p 'register "jira:seven" "Mina"))
           (moved (workbench-delivery--change other 'move "jira:seven" "C"))
           (renamed (workbench-delivery--change moved 'rename "A" "Reporting checks"))
           (workbench-delivery--plan renamed))
      (should (equal "A" (plist-get (workbench-delivery--person renamed "jira:one") :home)))
      (should (equal "C" (plist-get (workbench-delivery--person renamed "jira:seven") :home)))
      (should (equal "Mina  [jira:seven]" (workbench-delivery--person-name
                                           (workbench-delivery--person renamed "jira:seven"))))
      (should-error (workbench-delivery--change p 'register "jira:one" "Pat") :type 'user-error)
      (should-error (workbench-delivery--change p 'rename "A" "reporting") :type 'user-error)
      (should (equal "Reconciliation" (plist-get (workbench-delivery--flow p "A") :name)))
      (should-not (equal (workbench-delivery--id) (workbench-delivery--id))))))

(ert-deftest delivery/forget-removes-only-unallocated-people ()
  (test-delivery--work
    (let* ((p (workbench-test-delivery-plan))
           (named (workbench-delivery--change p 'register "local:x" "Mark"))
           (gone (workbench-delivery--change named 'forget "local:x")))
      (should (workbench-delivery--by-id (plist-get named :people) "local:x"))
      (should-not (workbench-delivery--by-id (plist-get gone :people) "local:x"))
      (should (= (length (plist-get p :people)) (length (plist-get gone :people))))
      (should-error (workbench-delivery--change p 'forget "jira:one") :type 'user-error)
      (should-error (workbench-delivery--change p 'forget "local:missing") :type 'user-error))))

(ert-deftest delivery/home-support-and-lead-are-independent ()
  (test-delivery--work
    (let* ((p (workbench-test-delivery-plan))
           (s (workbench-delivery--change p 'support "jira:six" "B"))
           (m (workbench-delivery--change s 'move "jira:six" "B")))
      (should (equal "C" (plist-get (workbench-delivery--person s "jira:six") :home)))
      (should (equal "jira:six" (plist-get (workbench-delivery--flow s "C") :lead)))
      (should (equal "B" (plist-get (workbench-delivery--person s "jira:six") :support)))
      (should-not (plist-get (workbench-delivery--person m "jira:six") :support))
      (should-not (plist-get (workbench-delivery--flow m "C") :lead))
      (should-error (workbench-delivery--change p 'lead "B" "jira:six") :type 'user-error)
      (should-error (workbench-delivery--change p 'support "jira:six" "C") :type 'user-error))))

(ert-deftest delivery/order-archive-and-unallocated-are-local-only ()
  (test-delivery--work
    (let* ((p (workbench-test-delivery-plan))
           (s (workbench-delivery--change p 'support "jira:six" "B"))
           (reordered (workbench-delivery--change s 'order "C" 0))
           (archived (workbench-delivery--change reordered 'archive "B")))
      (should (equal '("C" "A") (mapcar (lambda (f) (plist-get f :id))
                                         (workbench-delivery--flows archived))))
      (should (= (length (plist-get (workbench-delivery--model archived nil) :free)) 3))
      (should-not (plist-get (workbench-delivery--person archived "jira:six") :support))
      (should (equal (workbench-test-delivery-plan) p)))))

(ert-deftest delivery/wip-exception-needs-reason-and-does-not-duplicate-keys ()
  (test-delivery--work
    (let* ((p (workbench-test-delivery-plan))
           (over (workbench-delivery--change p 'start "B" "WB-111" nil "Paired migration"))
           (clear (workbench-delivery--change over 'release "B" "WB-111")))
      (should-error (workbench-delivery--change p 'start "B" "WB-111") :type 'user-error)
      (should-error (workbench-delivery--change p 'start "B" "WB-111" nil "  ") :type 'user-error)
      (should (equal "Paired migration" (plist-get (workbench-delivery--flow over "B") :exception)))
      (should-not (plist-get (workbench-delivery--flow clear "B") :exception))
      (should-error (workbench-delivery--change p 'next "A" "WB-102") :type 'user-error)
      (should-error (workbench-delivery--change p 'feature "B" "WB-10") :type 'user-error)
      (should-error (workbench-delivery--change p 'next "A" "WB-105") :type 'user-error)
      (should-error (workbench-delivery--change p 'next "A" "wb-105") :type 'user-error)
      (should-error (workbench-delivery--change p 'next "A" "WB-1) OR (id=0") :type 'user-error)
      (should-error (workbench-delivery--change p 'limit "A" 0) :type 'user-error)
      (should (workbench-delivery--change (workbench-delivery--change p 'limit "B" 2)
                                          'start "B" "WB-111")))))

(ert-deftest delivery/local-outcome-is-one-item-and-never-overlaps-a-ticket ()
  (test-delivery--work
    (let* ((empty (workbench-delivery--change (workbench-delivery--empty-plan) 'create "x" "X"))
           (p (workbench-delivery--change empty 'outcome "x" "Check the release")))
      (should (= (plist-get (workbench-delivery--model p nil) :wip) 1))
      (should-error (workbench-delivery--change p 'start "x" "WB-1") :type 'user-error)
      (should (equal 'empty (plist-get
                             (car (plist-get (workbench-delivery--model empty '(:wip nil)) :rows))
                             :state)))
      (dolist (data '(nil (:wip (:error "offline")) (:wip nil :refresh-failed t)))
        (should (eq 'unknown (plist-get (car (plist-get (workbench-delivery--model empty data)
                                                          :rows)) :state)))))))

(ert-deftest delivery/cold-reload-atomic-recovery-and-scope ()
  (test-delivery--work
    (let* ((a (workbench-delivery--store (workbench-test-delivery-plan) nil))
           (path (workbench-delivery--path))
           (next (workbench-delivery--change (car a) 'support "jira:six" "B"))
           (b (workbench-delivery--store next (cdr a))))
      (should (equal b (workbench-delivery--load)))
      (should (equal (plist-get (workbench-delivery--person (car b) "jira:six") :support) "B"))
      (should (equal (file-modes path) #o600))
      (should (equal (file-modes (file-name-directory path)) #o700))
      (should (equal (file-modes (concat path ".bak")) #o600))
      (should-error (workbench-delivery--store (car a) (cdr a)) :type 'user-error)
      (should (equal b (workbench-delivery--load)))
      (let ((workbench-jira-team-id "another"))
        (should-not (cdr (workbench-delivery--load)))
        (should-error (workbench-delivery--store (car b) nil) :type 'user-error))
      (let ((workbench/profile "personal"))
        (should-error (workbench-delivery--load) :type 'user-error))
      (with-temp-file path (insert "{broken"))
      (should-error (workbench-delivery--load) :type 'user-error)
      (workbench-delivery--store nil nil t)
      (should-not (plist-get (workbench-delivery--person (car (workbench-delivery--load))
                                                          "jira:six") :support))
      (should (equal (workbench-delivery--read-bytes (concat path ".replaced")) "{broken"))
      (delete-file path)
      (should-error (workbench-delivery--load) :type 'user-error)
      (should (workbench-delivery--store nil nil t)))))

(ert-deftest delivery/write-failure-preserves-last-good-plan-and-memory ()
  (test-delivery--work
    (let* ((saved (workbench-delivery--store (workbench-test-delivery-plan) nil))
           (workbench-delivery--plan (car saved))
           (workbench-delivery--token (cdr saved))
           (path (workbench-delivery--path))
           (rename (symbol-function 'rename-file)))
      (cl-letf (((symbol-function 'rename-file)
                 (lambda (from to &rest args)
                   (if (equal to path) (signal 'file-error '("Synthetic failure"))
                     (apply rename from to args)))))
        (should-error (workbench-delivery--save 'support "jira:six" "B") :type 'file-error))
      (should (equal saved (workbench-delivery--load)))
      (should (equal workbench-delivery--plan (car saved)))
      (should-not (directory-files (file-name-directory path) nil "^\\.plan-")))))

(ert-deftest delivery/plan-only-allows-planning-fields-and-local-files ()
  (test-delivery--work
    (let* ((p (workbench-test-delivery-plan))
           (bad (plist-put p :comments "Ticket detail must never be persisted")))
      (should-error (workbench-delivery--store bad nil) :type 'user-error)
      (let ((workbench-delivery-state-directory "/ssh:host.invalid:/tmp/remote/"))
        (should-error (workbench-delivery--path) :type 'user-error))
      (let ((path (workbench-delivery--path)))
        (make-directory (file-name-directory path) t)
        (make-symbolic-link "foreign" path)
        (should-error (workbench-delivery--load) :type 'user-error)))))

(ert-deftest delivery/heading-extraction-is-grounded-in-plain-jira-and-adf ()
  (let* ((adf (test-delivery--read
               "{\"type\":\"doc\",\"content\":[{\"type\":\"heading\",\"content\":[
                 {\"type\":\"text\",\"text\":\"Business Benefit\"}]},
                 {\"type\":\"paragraph\",\"content\":[{\"type\":\"text\",\"text\":\"Fewer checks.\"}]},
                 {\"type\":\"heading\",\"content\":[{\"type\":\"text\",\"text\":\"Other\"}]},
                 {\"type\":\"paragraph\",\"content\":[{\"type\":\"text\",\"text\":\"Not value\"}]}]}"))
         (sections (workbench-delivery--sections (workbench-delivery--plain adf)))
         (plain (workbench-delivery--sections
                 "h2. Problem\nOriginal words.\n*Acceptance criteria:* Keep A.\nDependencies: WB-1")))
    (should (equal (plist-get sections :value) "Fewer checks."))
    (should (equal (plist-get plain :value) "Original words."))
    (should (equal (plist-get plain :acceptance) "Keep A."))
    (should (equal (plist-get plain :dependency) "WB-1"))
    (should-not (workbench-delivery--sections "This probably saves hours. It might be delayed."))))

(ert-deftest delivery/field-precedence-and-missing-description ()
  (let* ((workbench-delivery-fields '((:value . "customfield_101")))
         (issue (workbench-delivery--parse-issue
                 (test-delivery--read
                  "{\"key\":\"WB-1\",\"fields\":{\"description\":\"Value: old\",
                 \"customfield_101\":\"Exact benefit\",\"assignee\":{\"accountId\":\"abc\"}}}") t))
         (blank (workbench-delivery--parse-issue (test-delivery--read
                                                 "{\"key\":\"WB-2\",\"fields\":{}}") t)))
    (should (equal (workbench-delivery--value issue) "Exact benefit"))
    (should (equal (plist-get issue :account-id) "abc"))
    (should (equal (plist-get (plist-get issue :evidence) :sources)
                   '((:value . "customfield_101"))))
    (should (equal (workbench-delivery--value blank) "Value not recorded"))
    (should (equal (workbench-delivery--comment-summary blank) "Comments unavailable"))))

(ert-deftest delivery/comment-states-and-correct-order ()
  (let* ((text "{\"comment\":{\"total\":2,\"comments\":[
                   {\"created\":\"2025-02-03T12:30:00Z\",\"author\":{\"displayName\":\"B\"},\"body\":\"Last\"},
                   {\"created\":\"2025-02-02T10:00:00Z\",\"author\":{\"displayName\":\"A\"},\"body\":\"First\"}]}}")
         (parsed (workbench-delivery--comments (test-delivery--read text)))
         (partial (workbench-delivery--comments (test-delivery--read
                                                 (string-replace ":2," ":3," text)))))
    (should (equal '("First" "Last") (mapcar (lambda (c) (plist-get c :body))
                                               (plist-get parsed :comments))))
    (should (equal (plist-get (plist-get parsed :latest) :author) "B"))
    (should (eq (plist-get partial :comment-state) 'partial))
    (should-not (plist-get partial :latest))
    (dolist (pair '(("{\"comment\":{\"total\":0,\"comments\":[]}}" . empty)
                    ("{\"comment\":{\"total\":0,\"comments\":null}}" . unavailable)
                    ("{\"comment\":{\"total\":1,\"comments\":[]}}" . unavailable)
                    ("{}" . unavailable)))
      (should (eq (plist-get (workbench-delivery--comments (test-delivery--read (car pair)))
                             :comment-state) (cdr pair))))))

(ert-deftest delivery/image-only-comment-keeps-the-thread-complete ()
  (let* ((text "{\"comment\":{\"total\":2,\"comments\":[
                 {\"created\":\"2025-02-03T12:30:00Z\",\"author\":{\"displayName\":\"B\"},
                  \"body\":{\"type\":\"doc\",\"content\":[{\"type\":\"mediaSingle\",\"content\":[]}]}},
                 {\"created\":\"2025-02-02T10:00:00Z\",\"author\":{\"displayName\":\"A\"},\"body\":\"First\"}]}}")
         (parsed (workbench-delivery--comments (test-delivery--read text))))
    (should (eq (plist-get parsed :comment-state) 'verified))
    (should (= 2 (length (plist-get parsed :comments))))
    (should (equal "[no text: image or attachment]" (plist-get (plist-get parsed :latest) :body)))))

(ert-deftest delivery/assigned-stories-follow-the-account-id-and-show-work-without-a-feature ()
  (test-delivery--work
    (let* ((workbench-jira-status-wip "In Progress")
           (members '((:id "jira:acc-1" :name "Mina") (:id "jira:acc-2" :name "Mina")
                      (:id "local:x" :name "Ivo")))
           (feature '(:key "WB-10" :doing ((:key "WB-2"))))
           (data (test-delivery--snapshot
                  :assigned (list (list :key "WB-1" :status "To Do" :parent "WB-10" :account-id "acc-1")
                                  (list :key "WB-2" :status "In Progress" :account-id "acc-1")
                                  (list :key "WB-4" :status "To Do" :account-id "acc-1")
                                  (list :key "WB-3" :status "To Do" :parent "WB-99" :account-id "acc-2"))))
           (people (workbench-delivery--assigned-people members feature (workbench-delivery--assignments data)))
           (row (list :assigned people)))
      ;; Two people share a display name. Only the account ID separates them.
      (should (equal '("WB-2" "WB-1" "WB-4") (mapcar (lambda (s) (plist-get s :key))
                                                     (plist-get (nth 0 people) :stories))))
      (should (equal "not under this Feature"
                     (plist-get (nth 2 (plist-get (nth 0 people) :stories)) :note)))
      (should (equal '("WB-3") (mapcar (lambda (s) (plist-get s :key))
                                       (plist-get (nth 1 people) :stories))))
      ;; WB-2 is a Story of the Feature. WB-1 names it as parent. Neither is tagged.
      (should (equal '(nil nil) (mapcar (lambda (s) (plist-get s :note))
                                        (seq-take (plist-get (nth 0 people) :stories) 2))))
      (should (equal "Feature WB-99" (plist-get (car (plist-get (nth 1 people) :stories)) :note)))
      ;; A name-only member is never matched to a Jira account.
      (should-not (plist-get (nth 2 people) :linked))
      (should-not (plist-get (nth 2 people) :stories))
      (should (string-match-p "WB-2, WB-1  \\+1" (workbench-delivery--assigned-summary row)))
      (should (string-match-p "Ivo  link a Jira account" (workbench-delivery--assigned-summary row)))
      ;; A failed read says so, and never reports nobody.
      (let* ((bad (plist-put (copy-sequence data) :assigned '(:error "x")))
             (failed (workbench-delivery--assigned-people
                      members feature (workbench-delivery--assignments bad))))
        (should (equal "Assigned Stories unavailable"
                       (workbench-delivery--assigned-summary (list :assigned failed))))))))

(ert-deftest delivery/assigned-read-accepts-only-exact-account-ids ()
  (let ((workbench-jira-project "WB") (workbench-jira-status-backlog "Backlog")
        (workbench/profile "work") jql)
    (cl-letf (((symbol-function 'workbench-delivery--worker-search) (lambda (&rest _) 'configuration))
              ((symbol-function 'workbench-delivery--raw)
               (lambda (args &optional _kind) (setq jql (nth 6 args)) [])))
      (should-not (workbench-delivery--assigned nil))
      (should-not (workbench-delivery--assigned '("bad id\" OR 1=1")))
      (should (null (workbench-delivery--assigned '("712020:abc" "bad\"")))))
    (should (string-match-p "assignee = \"712020:abc\"" jql))
    (should (string-match-p "statusCategory = \"In Progress\"" jql))
    (should-not (string-match-p "Backlog" jql))
    (cl-letf (((symbol-function 'workbench-delivery--worker-search) (lambda (&rest _) 'configuration))
              ((symbol-function 'workbench-delivery--raw) (lambda (&rest _) nil)))
      (should (workbench-jira-error-p (workbench-delivery--assigned '("acc-1")))))))

(ert-deftest delivery/verified-status-and-creation-age-are-separate ()
  (let ((json "{\"changelog\":{\"total\":1,\"histories\":[{\"created\":\"2025-02-01T12:00:00Z\",
                  \"items\":[{\"field\":\"status\",\"toString\":\"In Progress\"}]}]}}"))
    (should (equal "2025-02-01T12:00:00Z"
                   (workbench-delivery--status-since (test-delivery--read json) "In Progress")))
    (should-not (workbench-delivery--status-since (test-delivery--read json) "Done"))
    (should-not (workbench-delivery--status-since
                 (test-delivery--read (string-replace ":1," ":3," json)) "In Progress")))
  (cl-letf (((symbol-function 'float-time)
             (let ((original (symbol-function 'float-time)))
               (lambda (&optional time) (if time (funcall original time) 86400.0)))))
    (should (= 1 (workbench-delivery--age "1970-01-01T00:00:00Z")))
    (should-not (workbench-delivery--age "unavailable"))
    (should-not (workbench-delivery--age "2027-01-01T00:00:00Z"))))

(ert-deftest delivery/collection-batches-changes-and-skips-verified-unchanged-fields ()
  (test-delivery--work
    (let* ((stamp "2025-01-01 12:00:02")
           (data (test-delivery--snapshot :wip (list (list :key "WB-2" :updated stamp)
                                                      (list :key "WB-3" :updated stamp))
                                         :next (list (list :key "WB-1" :updated stamp))))
           calls batch)
      (cl-letf (((symbol-function 'workbench-delivery--raw)
                 (lambda (args &optional _)
                   (push args calls)
                   (mapcar (lambda (key) (list :key key :updated stamp :comment-state 'verified))
                           '("WB-1" "WB-2" "WB-3")))))
        (setq batch (workbench-delivery--batch data '("WB-3") '("WB-1") nil))
        (should (equal '("WB-3" "WB-1" "WB-2") (plist-get batch :wanted)))
        (should (= 1 (length calls)))
        (should (equal "key in (WB-3,WB-1,WB-2)" (car (last (car calls)))))
        (let ((known (workbench-delivery--known batch)))
          (should-not (plist-get (workbench-delivery--batch data '("WB-3") '("WB-1") known)
                                 :requested))
          (should (= 1 (length calls)))
          (setf (plist-get (car (plist-get data :wip)) :updated) "2025-01-02 12:00:02")
          (should (equal '("WB-2") (plist-get (workbench-delivery--batch data nil nil known)
                                               :requested)))
          (should (= 2 (length calls))))))))

(ert-deftest delivery/evidence-cap-does-not-starve-current-work ()
  (let* ((tickets (cl-loop for i from 1 to 160 collect (list :key (format "WB-%s" i))))
         (workbench-jira-project "WB") batch)
    (cl-letf (((symbol-function 'workbench-delivery--raw) #'ignore))
      (setq batch (workbench-delivery--batch (list :wip tickets) '("WB-160") '("WB-153") nil)))
    (should (equal '("WB-160" "WB-153") (seq-take (plist-get batch :wanted) 2)))
    (should (= (length (plist-get batch :missed)) 100))
    (should (= (length (plist-get batch :deferred)) 60))))

(ert-deftest delivery/late-and-failed-responses-cannot-erase-a-newer-snapshot ()
  (test-delivery--work
    (let* ((new (test-delivery--snapshot :wip '((:key "WB-3")) :next '((:key "WB-2"))))
           (saved (workbench-delivery--merge nil new 9))
           (partial (workbench-delivery--merge saved
                                               (test-delivery--snapshot :next '(:error "offline")) 10))
           (failed (workbench-delivery--merge partial nil 11)))
      (should (eq saved (workbench-delivery--merge saved '(:wip nil) 8)))
      (should (eq failed (workbench-delivery--merge failed new 10)))
      (should (eq failed (workbench-delivery--merge failed new 11)))
      (should (plist-get failed :refresh-failed))
      (should (equal '((:key "WB-2")) (plist-get (plist-get partial :last-rows) :next)))
      (should (equal (plist-get saved :last-good) (plist-get failed :last-good)))
      (should-not (workbench-delivery--known-p partial :next))
      (should (workbench-delivery--known-p partial :done))
      (should (string-prefix-p "Partial data" (workbench-delivery--freshness partial)))
      (should (string-prefix-p "Refresh failed" (workbench-delivery--freshness failed)))
      (should-not (plist-get (workbench-delivery--merge failed new 12) :refresh-failed)))))

(ert-deftest delivery/older-detail-and-failed-comments-retain-the-last-verification ()
  (let* ((prior '(:key "WB-1" :summary "New" :updated "2026-06-01T12:00:00Z"
                 :comments ((:body "Actual quote")) :comment-state verified))
         (old '(:key "WB-1" :summary "Old" :updated "2025-06-01T12:00:00Z"))
         (failure '(:key "WB-1" :updated "2026-06-02T12:00:00Z" :comment-state unavailable))
         (retained (workbench-delivery--preserve-evidence failure prior)))
    (should (equal "New" (plist-get (workbench-delivery--preserve-evidence old prior) :summary)))
    (should (equal (plist-get retained :comments) (plist-get prior :comments)))
    (should (equal "Comments unavailable" (workbench-delivery--comment-summary retained)))
    (should-not (workbench-delivery--known (list :evidence (list (cons "WB-1" retained)))))))

(ert-deftest delivery/moving-issues-and-duplicates-count-once ()
  (test-delivery--work
    (let* ((data (test-delivery--snapshot :wip '((:key "WB-1") (:key "WB-2") (:key "WB-2"))
                                          :next '((:key "WB-2") (:key "WB-3") (:key "WB-3"))
                                          :done '((:key "WB-1"))
                                          :recent '((:key "WB-1") (:key "WB-1"))))
           (model (workbench-delivery--model (workbench-delivery--empty-plan) data)))
      (should (= 1 (plist-get model :recent-count)))
      (should (= 1 (plist-get model :outside-count)))
      (should (equal '("WB-2") (workbench-delivery--keys (plist-get model :outside))))
      (should (equal '("WB-3") (workbench-delivery--keys (plist-get model :ready)))))))

(ert-deftest delivery/verified-history-is-never-derived-from-an-issue-update ()
  (let ((workbench-delivery-time-zone "UTC")
        (workbench-delivery--plan nil))
    (should (equal (workbench-delivery--previous-date
                    (workbench-delivery--time "2024-03-01T00:01:00Z")) "2024-02-29"))
    (let* ((issues '((:key "WB-1" :updated "2026-01-01T14:00:00Z")
                     (:key "WB-2" :updated "2026-01-02T03:00:00Z")))
           (events (workbench-delivery--events issues "2026-01-01")))
      (should (equal '("WB-1") (mapcar #'car events)))
      (should (equal (workbench-delivery--delivery-day (list :yesterday-known t :events events))
                     "WB-1 updated in Jira")))
    (let* ((stamp (workbench-delivery--time "2026-01-01T01:00:00Z"))
           (events (workbench-delivery--events
                    `((:key "WB-3" :comment-state verified :comments
                            ((:author "Kai" :body "Replayed." :stamp ,stamp))))
                    "2026-01-01")))
      (should (string-match-p "Kai commented.*Replayed"
                              (workbench-delivery--delivery-day
                               (list :yesterday-known t :events events)))))))

(ert-deftest delivery/feature-direct-stories-and-multiple-todos-are-independent-of-membership ()
  (test-delivery--work
    (let* ((p (workbench-delivery--change (workbench-delivery--empty-plan) 'create "A" "Flow"))
           (plan (workbench-delivery--change p 'feature "A" "WB-1"))
           (children '((:key "WB-1" :type "Feature" :status "In Progress")
                       (:key "WB-2" :type "Story" :parent "WB-1" :status "Done")
                       (:key "WB-3" :type "Story" :parent "WB-1" :status "In Progress")
                       (:key "WB-4" :type "Story" :parent "WB-1" :status "To Do")
                       (:key "WB-5" :type "Story" :parent "WB-1" :status "Next for development")
                       (:key "WB-6" :type "Story" :parent "WB-1" :status "Backlog")
                       (:key "WB-7" :type "Subtask" :parent "WB-3" :status "In Progress")
                       (:key "WB-8" :type "Story" :parent "WB-1" :status "Custom")))
           (data (test-delivery--snapshot :families (list :state 'complete :rows children)
                                          :wip '((:key "WB-1"))))
           (model (workbench-delivery--model plan data))
           (row (car (plist-get model :rows)))
           (feature (plist-get row :feature)))
      (should (= 1 (plist-get row :wip)))
      (should (= 0 (plist-get model :outside-count)))
      (should (= 6 (plist-get feature :total)))
      (should (equal '("WB-4" "WB-5") (workbench-delivery--keys (plist-get row :candidates))))
      (should (equal '("WB-6") (workbench-delivery--keys (plist-get feature :backlog))))
      (should (equal '("WB-8") (workbench-delivery--keys (plist-get feature :unknown))))
      (should-not (plist-get (workbench-delivery--flow plan "A") :items)))))

(ert-deftest delivery/feature-pagination-rejects-a-repeated-cloud-page ()
  (test-delivery--work
    (let ((page (vconcat (cons '(:key "WB-1" :type "Feature")
                               (cl-loop for i from 2 to 100
                                        collect (list :key (format "WB-%s" i) :parent "WB-1"
                                                      :type "Story")))))
          (calls 0) result)
      (cl-letf (((symbol-function 'workbench-delivery--raw)
                 (lambda (_args _kind) (cl-incf calls) page)))
        (setq result (workbench-delivery--families '("WB-1") #'workbench-delivery--raw)))
      (should (= 2 calls))
      (should (= 100 (length (plist-get result :rows))))
      (should (eq 'partial (plist-get result :state)))
      (should-not (plist-get (workbench-delivery--feature "WB-1" (list :families result))
                             :complete)))))

(ert-deftest delivery/canvas-all-scales-preserve-selection-and-fit-window ()
  (let ((model '(:rows ((:id "A") (:id "B") (:id "C") (:id "D")))))
    (dolist (width '(260 320 480 590 910 1110 1280 1440 1800 2560))
      (dolist (height '(310 528 660 880 1160))
        (dolist (z (cons nil workbench-cc-canvas--zoom-levels))
          (dolist (k '(1 2))
            (let* ((layout (workbench-delivery--layout (list width height k 100) model "C" z nil))
                   (cards (plist-get layout :cards)))
              (if (or (< width 278) (< height 425))
                  (should-not layout)
                (should (assoc "C" (plist-get layout :hits)))
                (let ((last-rect (cdar (last cards)))
                      (pad (plist-get layout :pad)))
                  (should (= (cadar cards) pad))
                  (should (= (+ (nth 0 last-rect) (nth 2 last-rect) pad) width)))
                (dolist (pair cards)
                  (pcase-let ((`(,x ,y ,w ,h) (cdr pair)))
                    (should (and (>= x 0) (>= y 0) (<= (+ x w) width) (<= (+ y h) height)))
                    (should (workbench-cc-canvas--inside-p (cdr pair) x y))))))))))))

(ert-deftest delivery/scaled-view-follows-font-and-keeps-manual-zoom-and-selection ()
  (let ((model '(:rows ((:id "A") (:id "B") (:id "C") (:id "D") (:id "E") (:id "F")))))
    (dolist (k '(1 2))
      (dolist (layout '(workbench-delivery--rows-layout workbench-delivery--layout))
        (let* ((viewport (list 1920 1050 k 150 150))
               (automatic (funcall layout viewport model "F" nil nil))
               (manual (funcall layout viewport model "F" 100 nil)))
          (should (= 150 (plist-get automatic :zoom)))
          (should (= 100 (plist-get manual :zoom)))
          (should (assoc "F" (plist-get automatic :hits)))))
      (should-not (workbench-delivery--rows-layout (list 430 900 k 38 150) model "A" nil nil)))))

(ert-deftest delivery/narrow-canvas-footer-fits-large-fonts-and-keeps-help ()
  ;; At 150%, a 510px window can fit the Canvas but only 37 text cells.
  (with-temp-buffer
    (let ((workbench-delivery--model nil))
      (cl-letf (((symbol-function 'workbench-cc-canvas--image)
                 (lambda (&rest _) '(image :type canvas :data [])))
                ((symbol-function 'workbench-delivery--paint) #'ignore)
                ((symbol-function 'workbench-canvas-refresh) #'ignore))
        (dolist (cols '(18 23 26 32 33 37 42 45 46 58 85 160))
          (workbench-delivery--render-canvas
           (list :columns cols :width 490 :height 590 :k 1 :zoom 100))
          (forward-line 1)
          (let ((footer (buffer-substring (point) (point-max))))
            (should (< (string-width footer) cols))
            (when (< cols 46) (should (string-match-p "[?] keys" footer)))
            (when (>= cols 33)
              (dolist (step '(-1 0 1))
                (should (text-property-any (point) (point-max) 'workbench-cc-zoom-step step))))))))))

(ert-deftest delivery/rows-fit-every-workflow-in-one_column-at-every-scale ()
  (let ((model '(:rows ((:id "A") (:id "B") (:id "C")))))
    (dolist (width '(700 910 1280 1800 2560))
      (dolist (height '(640 760 900 1160))
        (dolist (z (cons nil workbench-cc-canvas--zoom-levels))
          (dolist (open '(nil t))
            (let ((layout (workbench-delivery--rows-layout (list width height 1 100) model "C" z open)))
              (when layout
                (should (assoc "C" (plist-get layout :hits)))
                (dolist (pair (plist-get layout :cards))
                  (pcase-let ((`(,x ,y ,w ,h) (cdr pair)))
                    (should (and (>= x 0) (>= y 0) (<= (+ x w) width) (<= (+ y h) height)))))
                ;; Cards stack in one column, top to bottom, never side by side.
                (should (= 1 (length (seq-uniq (mapcar (lambda (c) (nth 0 (cdr c)))
                                                        (plist-get layout :cards))))))))))))
    ;; A tall window shows all three at once. Only a short one pages.
    (should (= 3 (length (plist-get (workbench-delivery--rows-layout '(1440 900 1 100) model "A" nil nil)
                                    :cards))))
    (should-not (workbench-delivery--rows-layout '(380 900 1 100) model "A" nil nil))))

(ert-deftest delivery/inline-tickets-include-the-plan-and-jira-assignment-only-once ()
  (test-delivery--work
    (let* ((data (test-delivery--snapshot
                  :assigned '((:key "WB-1" :type "Story" :status "In Progress" :summary "A"
                               :account-id "one" :assignee "Mina")
                              (:key "WB-9" :type "Feature" :status "In Progress" :account-id "one"))
                  :families '(:state complete :rows ((:key "WB-9" :type "Feature" :status "In Progress")))
                  :wip '((:key "WB-1" :type "Story" :status "In Progress")
                         (:key "WB-5" :type "Task" :status "In Progress"))
                  :tasks nil))
           (plan (workbench-delivery--change (workbench-delivery--empty-plan) 'create "A" "Flow"))
           (plan (workbench-delivery--change plan 'register "jira:one" "Mina"))
           (plan (workbench-delivery--change plan 'move "jira:one" "A"))
           (plan (workbench-delivery--change plan 'start "A" "WB-5"))
           (model (workbench-delivery--model plan data))
           (row (car (plist-get model :rows)))
           (layout (workbench-delivery--rows-layout '(1440 800 1 100) model "A" nil nil "WB-5")))
      (should (= 2 (workbench-delivery--assigned-count row)))
      (should (string-match-p "·   2 active" (workbench-delivery--wip-label row)))
      (should-not (string-match-p "active" (workbench-delivery--wip-label
                                            (list :flow '(:limit 1) :wip 0 :state 'empty))))
      (should (equal '("WB-1" "WB-5") (workbench-delivery--keys (plist-get row :tickets))))
      (should (equal "Mina" (plist-get (car (plist-get row :tickets)) :assignee)))
      (should (plist-get (car (plist-get row :tickets)) :also-assigned))
      (should-not (plist-get (cadr (plist-get row :tickets)) :also-assigned))
      (should (assoc '("A" . "WB-1") (plist-get layout :hits)))
      (should (assoc '("A" . "WB-5") (plist-get layout :hits)))
      (should-not (assoc '("A" . "WB-9") (plist-get layout :hits))))))

(defun test-delivery--history (&rest entries)
  "Build a Jira search reply from ENTRIES of (KEY ACCOUNT RESOLVED)."
  (test-delivery--read
   (format "{\"isLast\":true,\"issues\":[%s]}"
           (mapconcat (lambda (e)
                        (format "{\"key\":\"%s\",\"fields\":{\"summary\":\"S %s\",\"resolutiondate\":\"%s\",
                                 \"assignee\":{\"accountId\":\"%s\",\"displayName\":\"N %s\"}}}"
                                (nth 0 e) (nth 0 e) (nth 2 e) (nth 1 e) (nth 1 e)))
                      entries ","))))

(ert-deftest delivery/working-days-without-a-delivery-skip-weekends ()
  (let ((workbench-delivery-time-zone "UTC") (workbench-delivery-count-weekends nil))
    ;; Friday 18 Dec 2026 to Monday 21 Dec is one working day. To Wednesday is three.
    (should (= 0 (workbench-delivery--days-without "2026-12-18" "2026-12-18")))
    (should (= 1 (workbench-delivery--days-without "2026-12-18" "2026-12-21")))
    (should (= 3 (workbench-delivery--days-without "2026-12-18" "2026-12-23")))
    (should (= 1 (workbench-delivery--days-without "2026-12-17" "2026-12-18")))
    (let ((workbench-delivery-count-weekends t))
      (should (= 5 (workbench-delivery--days-without "2026-12-18" "2026-12-23"))))))

(ert-deftest delivery/yesterday-uses-distinct-issues-and-linking-uses-only-account-ids ()
  (test-delivery--work
    (let* ((workbench-delivery-time-zone "UTC") (workbench-delivery-count-weekends nil)
           (workbench-jira-status-wip "In Progress")
           (checked (float-time (date-to-time "2026-12-23T09:00:00+0000")))
           (members '((:id "jira:acc-1" :name "Mina") (:id "jira:acc-2" :name "Ivo")
                      (:id "local:x" :name "Pia")))
           (rows (workbench-delivery--history-rows
                  (test-delivery--history
                   ;; Two issues linked to Mina resolved yesterday and one to Ivo on Friday.
                   '("WB-1" "acc-1" "2026-12-22T10:00:00.000+0000")
                   '("WB-2" "acc-1" "2026-12-22T15:30:00.000+0000")
                   '("WB-3" "acc-2" "2026-12-18T09:00:00.000+0000")
                   ;; Someone outside this workflow with the same display name never counts.
                   '("WB-4" "acc-9" "2026-12-22T11:00:00.000+0000"))))
           (data (list :assigned nil :checked checked :history (list :rows rows :fetched checked)))
           (people (workbench-delivery--assigned-people members nil (workbench-delivery--assignments data)))
           (row (list :assigned people
                      :delivered (workbench-delivery--delivery-state members data))))
      (should (= 4 (length rows)))
      (should (equal "No active Jira assignment    ·    WB-2 resolved 2026-12-22"
                     (workbench-delivery--person-context (nth 0 people))))
      (should (equal "No active Jira assignment    ·    WB-3 resolved 2026-12-18"
                     (workbench-delivery--person-context (nth 1 people))))
      (should-not (plist-get (nth 1 people) :delivered))
      (should (equal "Link a Jira account" (workbench-delivery--person-context (nth 2 people))))
      ;; Yesterday includes all recorded resolutions linked to the workflow's accounts.
      (should (equal '("WB-1" "WB-2")
                     (mapcar (lambda (r) (plist-get r :key))
                             (sort (copy-sequence (plist-get (plist-get row :delivered) :yesterday))
                                   (lambda (a b) (string< (plist-get a :key) (plist-get b :key)))))))
      (should (equal "2 issues resolved yesterday" (workbench-delivery--delivery-summary row)))
      ;; Without a resolution yesterday, show a dated reference at workflow level.
      (let* ((quiet (list :checked checked
                          :history (list :rows (seq-filter (lambda (r) (equal "acc-2" (plist-get r :account-id)))
                                                           rows)
                                         :fetched checked)))
             (qrow (list :assigned (workbench-delivery--assigned-people members nil (workbench-delivery--assignments quiet))
                         :delivered (workbench-delivery--delivery-state members quiet))))
        (should (equal "WB-3 resolved 3 working days ago"
                       (workbench-delivery--delivery-summary qrow))))
      ;; An unreadable history says so and never reports a clean record.
      (let* ((bad (list :checked checked :history '(:error network)))
             (brow (list :delivered (workbench-delivery--delivery-state members bad))))
        (should (equal "Delivery history unavailable" (workbench-delivery--delivery-summary brow))))
      ;; Nobody linked to Jira: ask for accounts, count nothing.
      (should (string-match-p "Link Jira accounts"
                              (workbench-delivery--delivery-summary
                               (list :delivered (workbench-delivery--delivery-state
                                                 '((:id "local:x")) data))))))))

(ert-deftest delivery/history-request-uses-only-exact-account-ids ()
  (let ((workbench-jira-project "WB") url)
    (cl-letf (((symbol-function 'workbench-delivery--api-get)
               (lambda (_job resource callback) (setq url resource) (funcall callback 'ok))))
      (workbench-delivery--api-history '("712020:abc" "bad id\" OR 1=1") #'ignore)
      (let ((jql (url-unhex-string url)))
        (should (string-match-p "assignee in (\"712020:abc\")" jql))
        (should-not (string-match-p "OR 1=1" jql))
        (should (string-match-p "resolved >= startOfDay" jql)))
      (let (reply)
        (workbench-delivery--api-history nil (lambda (r) (setq reply r)))
        (should (eq reply 'configuration))))))

(ert-deftest delivery/a-feature-held-by-someone-in-the-workflow-is-its-feature ()
  (test-delivery--work
    (let* ((workbench-jira-status-wip "In Progress")
           (workbench-delivery-feature-types '("Feature"))
           ;; Workflow C starts without a Feature linked by hand.
           (plan (workbench-delivery--change (workbench-test-delivery-plan) 'feature "C" nil))
           (held (lambda (&rest stories)
                   (test-delivery--snapshot :assigned stories)))
           (feature-of (lambda (data id)
                         (workbench-delivery--by-id
                          (plist-get (workbench-delivery--model plan data) :rows) id))))
      ;; Workflow C has Jules (jira:six). Jules holds Feature WB-70 and C has no Feature.
      (let ((row (funcall feature-of
                          (funcall held (list :key "WB-70" :type "Feature" :status "In Progress"
                                              :summary "Held" :account-id "six"))
                          "C")))
        (should (equal '("WB-70") (plist-get row :feature-keys)))
        (should (equal "WB-70" (plist-get (plist-get row :feature) :key)))
        (should (equal "Jules" (plist-get (plist-get row :feature) :source)))
        (should-not (plist-get row :feature-warning))
        ;; Work under the held Feature is not tagged as outside it.
        (should-not (plist-get row :mismatch)))
      ;; Two held Features are an exception that carries both and a warning.
      (let ((row (funcall feature-of
                          (funcall held
                                   (list :key "WB-70" :type "Feature" :status "In Progress" :account-id "six")
                                   (list :key "WB-71" :type "Feature" :status "In Progress" :account-id "six"))
                          "C")))
        (should (equal '("WB-70" "WB-71") (plist-get row :feature-keys)))
        (should (plist-get row :feature-warning))
        (should (plist-get (plist-get row :feature) :multiple))
        (should (equal '("WB-70" "WB-71") (plist-get (plist-get row :feature) :keys)))
        (should (= 2 (length (plist-get row :feature-objects)))))
      ;; A Feature linked by hand stays, and a different held one makes it an exception.
      (let ((row (funcall feature-of
                          (funcall held (list :key "WB-99" :type "Feature" :status "In Progress"
                                              :account-id "one"))
                          "A")))
        (should (equal '("WB-10" "WB-99") (plist-get row :feature-keys)))
        (should (plist-get row :feature-warning)))
      ;; The same Feature held and linked by hand is one Feature, not an exception.
      (let ((row (funcall feature-of
                          (funcall held (list :key "WB-10" :type "Feature" :status "In Progress"
                                              :account-id "one"))
                          "A")))
        (should (equal '("WB-10") (plist-get row :feature-keys)))
        (should-not (plist-get row :feature-warning)))
      ;; A Feature another workflow links by hand belongs to that workflow only.
      (let ((row (funcall feature-of
                          (funcall held (list :key "WB-10" :type "Feature" :status "In Progress"
                                              :account-id "six"))
                          "C")))
        (should-not (member "WB-10" (plist-get row :feature-keys))))
      (should-not (plist-get
                   (funcall feature-of
                            (funcall held '(:key "WB-invalid" :type "Feature" :status "In Progress"
                                             :account-id "six")) "C")
                   :feature-keys))
      ;; A Story is never taken for a Feature. Nobody holding one means no Feature.
      (let ((row (funcall feature-of
                          (funcall held (list :key "WB-5" :type "Story" :status "In Progress"
                                              :account-id "six"))
                          "C")))
        (should-not (plist-get row :feature-keys))
        (should-not (plist-get row :feature))))))

(ert-deftest delivery/distinct-preserves-first-record-and-source-order ()
  (let* ((first '(:key "WB-1" :summary "First"))
         (second '(:key "WB-2"))
         (rows (list first second '(:key "WB-1" :summary "Later"))))
    (should (equal (list first second) (workbench-delivery--distinct rows)))
    (should (= (length rows) 3))))

(ert-deftest delivery/one-assignment-pass-per-workflow-and-history-index-per-snapshot ()
  (test-delivery--work
    (let* ((plan (workbench-delivery--change (workbench-test-delivery-plan) 'feature "B" nil))
           (start (copy-tree plan))
           (held (symbol-function 'workbench-delivery--held-features))
           (latest (symbol-function 'workbench-delivery--latest-resolutions))
           (scans 0) (indexes 0)
           (data (test-delivery--snapshot
                  :assigned '((:key "WB-11" :type "Feature" :status "In Progress" :account-id "one"))
                  :next '((:key "WB-4" :parent "WB-11" :status "Next")
                          (:key "WB-105" :status "Next")
                          (:key "WB-5" :status "Next") (:key "WB-5" :status "Next" :summary "Later"))))
           (original (copy-tree data)))
      (cl-letf (((symbol-function 'workbench-delivery--held-features)
                 (lambda (&rest args) (cl-incf scans) (apply held args)))
                ((symbol-function 'workbench-delivery--latest-resolutions)
                 (lambda (snapshot) (cl-incf indexes) (funcall latest snapshot))))
        (cl-flet ((choices ()
                    (let* ((rows (plist-get (workbench-delivery--model plan data) :rows))
                           (row (workbench-delivery--by-id rows "B")))
                      (workbench-delivery--keys (plist-get row :candidates)))))
          (should (equal '("WB-5") (choices)))
          (should (= scans 3))
          (should (= indexes 1))
          (should (equal data original))
          (should (equal plan start))
          ;; No retained claim when the next read no longer assigns the Feature.
          (setq data (plist-put data :assigned nil))
          (should (equal '("WB-4" "WB-5") (choices)))
          (should (= indexes 2)))))))

(ert-deftest delivery/page-navigation-never-touches-the-resolution-history ()
  ;; The return stack and the delivery history once shared a name, so going back wiped it.
  (should-not (eq 'workbench-delivery--history 'workbench-delivery--resolutions))
  (with-temp-buffer
    (let ((workbench-delivery--resolutions (list :rows '((:key "WB-1")) :fetched 1))
          (workbench-delivery--history nil)
          (workbench-delivery--page 'overview)
          (workbench-delivery--selected "A") (workbench-delivery--target nil)
          (workbench-delivery--ticket nil) (workbench-delivery--model nil) (workbench-delivery--new-page nil)
          (workbench-delivery--canvas nil) (workbench-cc--data nil))
      (cl-letf (((symbol-function 'workbench-delivery-render) #'ignore)
                ((symbol-function 'workbench-delivery--request-detail) #'ignore)
                ((symbol-function 'workbench-delivery--cancel-detail) #'ignore))
        (workbench-delivery--goto 'tasks)
        (should (equal '((:key "WB-1")) (plist-get workbench-delivery--resolutions :rows)))
        (workbench-delivery-back)
        (workbench-delivery-overview)
        (should (equal '((:key "WB-1")) (plist-get workbench-delivery--resolutions :rows)))
        (should (eq 'overview workbench-delivery--page))))))

(ert-deftest delivery/the-lead-is-listed-before-the-other-people ()
  (test-delivery--work
    (let* ((plan (workbench-test-delivery-plan))
           (names (lambda (p id field) (mapcar (lambda (m) (plist-get m :name))
                                               (workbench-delivery--members p id field)))))
      ;; Workflow A has Mina (lead) then Ivo. Make Ivo the lead and he moves up.
      (should (equal '("Mina" "Ivo") (funcall names plan "A" :home)))
      (let ((swapped (workbench-delivery--change plan 'lead "A" "jira:two")))
        (should (equal '("Ivo" "Mina") (funcall names swapped "A" :home)))
        (should (string-match-p "\\`Ivo (lead), Mina"
                                (workbench-delivery--people-label
                                 (list :flow (workbench-delivery--flow swapped "A")
                                       :members (workbench-delivery--members swapped "A" :home))))))
      ;; With no lead the plan order stays. Supporting people are never reordered.
      (let ((none (workbench-delivery--change plan 'lead "A" nil)))
        (should (equal '("Mina" "Ivo") (funcall names none "A" :home)))))))

(ert-deftest delivery/descriptions-keep-their-markdown-structure ()
  (let* ((adf "{\"type\":\"doc\",\"content\":[
   {\"type\":\"heading\",\"attrs\":{\"level\":2},\"content\":[{\"type\":\"text\",\"text\":\"Scope\"}]},
   {\"type\":\"paragraph\",\"content\":[
     {\"type\":\"text\",\"text\":\"Needs \"},
     {\"type\":\"text\",\"text\":\"User ID\",\"marks\":[{\"type\":\"strong\"}]},
     {\"type\":\"text\",\"text\":\" and \"},
     {\"type\":\"text\",\"text\":\"a.b\",\"marks\":[{\"type\":\"code\"}]},
     {\"type\":\"text\",\"text\":\" see \"},
     {\"type\":\"text\",\"text\":\"the page\",\"marks\":[{\"type\":\"link\",\"attrs\":{\"href\":\"https://x.example/p\"}}]}]},
   {\"type\":\"bulletList\",\"content\":[
     {\"type\":\"listItem\",\"content\":[{\"type\":\"paragraph\",\"content\":[{\"type\":\"text\",\"text\":\"one\"}]},
       {\"type\":\"orderedList\",\"content\":[{\"type\":\"listItem\",\"content\":[{\"type\":\"paragraph\",\"content\":[{\"type\":\"text\",\"text\":\"inner\"}]}]}]}]},
     {\"type\":\"listItem\",\"content\":[{\"type\":\"paragraph\",\"content\":[{\"type\":\"text\",\"text\":\"two\"}]}]}]},
   {\"type\":\"codeBlock\",\"attrs\":{\"language\":\"sql\"},\"content\":[{\"type\":\"text\",\"text\":\"select 1\"}]},
   {\"type\":\"blockquote\",\"content\":[{\"type\":\"paragraph\",\"content\":[{\"type\":\"text\",\"text\":\"quoted\"}]}]},
   {\"type\":\"mediaSingle\",\"content\":[]}]}")
         (md (workbench-delivery--markdown (test-delivery--read adf))))
    (should (string-match-p "^## Scope$" md))
    (should (string-match-p "Needs \\*\\*User ID\\*\\* and `a.b` see \\[the page\\](https://x.example/p)" md))
    (should (string-match-p "^- one\n  1\\. inner\n- two$" md))
    (should (string-match-p "```sql\nselect 1\n```" md))
    (should (string-match-p "^> quoted$" md))
    (should (string-match-p "\\[attachment\\]" md))
    ;; A plain string is already text. An empty document is no description.
    (should (equal "as written" (workbench-delivery--markdown "as written")))
    (should-not (workbench-delivery--markdown (test-delivery--read "{\"type\":\"doc\",\"content\":[]}")))
    (should-not (workbench-delivery--markdown nil))
    ;; Showing it keeps the words, drops the markers and adds faces.
    (let ((shown (workbench-delivery--markdown-text md)))
      (should (string-match-p "Scope" shown))
      (should-not (string-match-p "\\*\\*" shown))
      (should-not (string-match-p "^## " shown))
      ;; A link names where it goes, not its whole address.
      (should (string-match-p "the page ↗ x\\.example" shown))
      (should-not (string-match-p "https://" shown))
      (should (eq 'bold (get-text-property (string-match "User ID" shown) 'face shown)))
      (should (eq 'link (get-text-property (string-match "the page" shown) 'face shown)))
      (should (eq 'font-lock-string-face (get-text-property (string-match "a\\.b" shown) 'face shown)))
      (should (string-match-p "• one" shown))
      (should (string-match-p "1\\. inner" shown)))))

(ert-deftest delivery/feature-inspection-stays-on-the-workflow-heading ()
  (test-delivery--work
    (let* ((workbench-delivery--page 'overview)
           (workbench-delivery--target nil)
           (workbench-delivery--selected "A")
           (workbench-delivery--model
            '(:rows ((:id "A" :feature-keys ("WB-10" "WB-11")
                      :feature-objects ((:key "WB-10" :summary "One") (:key "WB-11" :summary "Two"))
                      :tickets ((:key "WB-1" :type "Task"))))))
           selected)
      (cl-letf (((symbol-function 'workbench-delivery--choose)
                 (lambda (_prompt entries) (cdr (nth 1 entries))))
                ((symbol-function 'workbench-delivery--goto)
                 (lambda (page _ key &optional _owner) (setq selected (cons page key)))))
        (workbench-delivery-inspect)
        (should (equal '(source . "WB-11") selected))
        (should (equal '(("A" . "WB-1")) (workbench-delivery--children)))
        (workbench-delivery--select (car (workbench-delivery--children)))
        (workbench-delivery-inspect)
        (should (equal '(source . "WB-1") selected))))))

(ert-deftest delivery/long-text-wraps-at-a-reading-width-with-hanging-indents ()
  (let* ((long (concat (propertize "word " 'face 'bold) (mapconcat #'identity (make-list 30 "plain") " ")))
         (wrapped (workbench-delivery--wrap-text long 40)))
    (dolist (line (split-string wrapped "\n")) (should (<= (string-width line) 40)))
    ;; Faces survive the split. Nothing is lost or invented.
    (should (eq 'bold (get-text-property 0 'face wrapped)))
    (should (equal (split-string (substring-no-properties long))
                   (split-string (substring-no-properties wrapped)))))
  ;; A bullet's continuation lines hang under its text. Code is never wrapped.
  (let* ((item (concat "• " (mapconcat #'identity (make-list 20 "alpha") " ")))
         (lines (split-string (workbench-delivery--wrap-text item 30) "\n")))
    (should (> (length lines) 1))
    (dolist (line (cdr lines)) (should (string-prefix-p "  alpha" line))))
  (let ((code (propertize "  select a_very_long_column_name from a_very_long_table_name where x" 'face 'font-lock-string-face)))
    (should (equal code (workbench-delivery--wrap-text code 20))))
  (should (equal "short" (workbench-delivery--wrap-text "short" 40))))

(ert-deftest delivery/status-badge-and-sticky-header-name-the-ticket ()
  (let ((workbench-jira-status-wip "In Progress"))
    (should (string-match-p "Done" (workbench-delivery--status-badge "Done")))
    (should (eq 'success (plist-get (get-text-property 1 'face (workbench-delivery--status-badge "Done")) :inherit)))
    (should (eq 'error (plist-get (get-text-property 1 'face (workbench-delivery--status-badge "Blocked")) :inherit)))
    (should (string-match-p "Status unknown" (workbench-delivery--status-badge nil)))
    (let ((line (workbench-delivery--header-line
                 "WB-1" (list :type "Story" :status "Done" :assignee "Mina" :summary "Fix the thing"))))
      (should (string-match-p "WB-1.*Story.*Done.*Mina.*Fix the thing" line)))))

(ert-deftest delivery/a-feature-lists-its-stories-by-state-as-links ()
  (let* ((workbench-delivery--page 'source)
         (feature (list :total 3
                        :doing (list (list :key "WB-2" :summary "Working" :assignee "Ivo"))
                        :todo (list (list :key "WB-3" :summary "Soon"))
                        :done (list (list :key "WB-1" :summary "Finished" :assignee "Mina"))))
         (text (with-temp-buffer
                 (let ((workbench-delivery--text-width 90))
                   (workbench-delivery--feature-stories-text feature))
                 (buffer-string))))
    (should (string-match-p "Stories   ·   3" text))
    ;; Groups appear in working order, and each Story is a link.
    (should (< (string-match "IN PROGRESS" text) (string-match "TO DO" text) (string-match "DONE" text)))
    (should (string-match-p "WB-2   Working    —  Ivo" text))
    (dolist (key '("WB-1" "WB-2" "WB-3"))
      (should (equal key (get-text-property (string-match key text) 'delivery-link text))))))

(ert-deftest delivery/same-size-ticket-headers-have-independent-canvas-images ()
  (cl-letf (((symbol-function 'workbench-cc-canvas-available-p) (lambda () t))
            ((symbol-function 'canvas-refresh) #'ignore)
            ((symbol-function 'create-image)
             (lambda (data type _p &rest props)
               (append (list 'image :type type :data data) props))))
    (let* ((make-header (lambda (key)
                          (car (workbench-delivery--hero-image
                                (list :key key :status "Done") nil (selected-window)))))
           (one (cdr (funcall make-header "WB-1")))
           (two (cdr (funcall make-header "WB-2"))))
      (should (= (plist-get one :height) (plist-get two :height)))
      (should-not (eq (plist-get one :id) (plist-get two :id))))))

(ert-deftest delivery/the-graphic-header-paints-every-part-where-it-belongs ()
  (let* ((workbench-jira-status-wip "In Progress") (workbench-jira-stale-days 14)
         (colours (workbench-delivery--palette)) (k 1) (width 900)
         (fonts (workbench-cc-canvas--fonts k 100))
         (issue (list :key "WB-1" :type "Story" :status "Done" :priority "Highest"
                      :summary "A title" :assignee "Mina Jones"
                      :created "2026-12-01T10:00:00.000+0000" :updated "2026-12-22T10:00:00.000+0000"))
         (plain (workbench-delivery--hero-ops issue nil width fonts k colours))
         (feature (list :complete t :total 10 :done (make-list 4 nil) :doing (make-list 2 nil)))
         (rich (workbench-delivery--hero-ops issue feature width fonts k colours))
         (long (workbench-delivery--hero-ops
                (plist-put (copy-sequence issue) :summary (mapconcat #'identity (make-list 40 "wordy") " "))
                nil width fonts k colours)))
    ;; A Feature's bar adds a row, and a long title takes a second line.
    (should (> (car rich) (car plain)))
    (should (> (car long) (car plain)))
    (let* ((h (car plain)) (surface (workbench-canvas-make-surface width h (plist-get colours :bg)))
           (brush (workbench-delivery--make-brush :surface surface :colours colours :fonts fonts :scale k))
           (vec (workbench-canvas-surface-vec surface)) (bg (plist-get colours :bg)))
      (workbench-delivery--box brush 0 0 width h :panel 14)
      (dolist (op (cdr plain)) (funcall op brush))
      ;; The status pill sits in the top row at the right. It once drew at the bottom.
      (should-not (cl-loop for x from (- width 110) to (- width 30) never
                           (cl-loop for y from 20 to 40 thereis (/= (aref vec (+ x (* y width))) (aref vec 5)))))
      (should (< (car plain) 260))
      (ignore bg))))

(ert-deftest delivery/a-feature-of-sub-tasks-still-shows-its-progress ()
  (let* ((workbench-jira-status-wip "In Progress")
         (rel (lambda (key status) (list :relation "Child" :key key :summary key :status status)))
         (issue (list :related (list (funcall rel "WB-1" "Done") (funcall rel "WB-2" "Done")
                                     (funcall rel "WB-3" "In Progress") (funcall rel "WB-4" "To Do")
                                     (funcall rel "WB-5" "Discarded") (funcall rel "WB-6" nil)
                                     (list :relation "Linked" :key "WB-9" :summary "x"))))
         (f (workbench-delivery--children-feature issue)))
    ;; Only children count, whatever their type, grouped by the status Jira reports.
    (should (= 6 (plist-get f :total)))
    (should (equal '("WB-1" "WB-2") (mapcar (lambda (c) (plist-get c :key)) (plist-get f :done))))
    (should (equal '("WB-3") (mapcar (lambda (c) (plist-get c :key)) (plist-get f :doing))))
    (should (equal '("WB-4") (mapcar (lambda (c) (plist-get c :key)) (plist-get f :todo))))
    (should (equal '("WB-5") (mapcar (lambda (c) (plist-get c :key)) (plist-get f :discarded))))
    (should (equal '("WB-6") (mapcar (lambda (c) (plist-get c :key)) (plist-get f :unknown))))
    (should-not (workbench-delivery--children-feature (list :related (list (list :relation "Linked" :key "WB-9")))))
    ;; The list heading says children, and discarded work is shown, not hidden.
    (let ((text (with-temp-buffer (let ((workbench-delivery--text-width 90)
                                        (workbench-delivery--page 'source))
                                    (workbench-delivery--feature-stories-text f))
                                  (buffer-string))))
      (should (string-match-p "Children   ·   6" text))
      (should (string-match-p "DISCARDED  ·  1" text)))))

(ert-deftest delivery/headings-stand-out-and-hard-breaks-do-not-skew-the-text ()
  (let* ((md (concat "## Goal\n\nMake the thing.  \n  Then stop.\n\n### Detail\n\n"
                     "**Value:** cheaper\n\n- top\n  - nested\n    - deepest\n\n```\ncode\n```"))
         (shown (workbench-delivery--markdown-text md)))
    ;; Bigger headings are larger and carry a rule. The first has no blank line above it.
    (let ((face (get-text-property 0 'face shown)))
      (should (> (plist-get face :height) 1.2))
      (should (eq 'bold (plist-get face :weight))))
    (should (string-match-p "\\`Goal\n─+\n" shown))
    (let ((face (get-text-property (string-match "Detail" shown) 'face shown)))
      (should (< (plist-get face :height) (plist-get (get-text-property 0 'face shown) :height))))
    ;; Only the larger headings get a rule.
    (should-not (string-match-p "Detail\n─" shown))
    ;; A hard break and its leading blanks do not leave stray spaces or a sideways line.
    (should-not (string-match-p " $\\| \n" (substring shown 0 (string-match " code " shown))))
    (should (string-match-p "Make the thing\\.\nThen stop\\." shown))
    ;; A bold label reads as a small heading. Nested bullets change shape by depth.
    (should (eq 'font-lock-keyword-face
                (plist-get (get-text-property (string-match "Value:" shown) 'face shown) :inherit)))
    (should (string-match-p "• top\n  ◦ nested\n    ▪ deepest" shown))
    ;; Code is set apart from the prose.
    (should (get-text-property (string-match "code" shown) 'face shown))))

(ert-deftest delivery/lines-an-author-wrapped-by-hand-are-rejoined ()
  (let ((joined (workbench-delivery--join-soft-breaks
                 (concat "Test and production keep  \n  their dedicated job clusters.\n\n"
                         "First sentence.  \nSecond line stays.\n\n"
                         "Intro:  \n- item  \n  continues here\n\n"
                         "wrapped in  \nthree  \nparts"))))
    ;; Mid-sentence breaks join. Breaks after a full stop or colon, and before a list, stay.
    (should (string-match-p "Test and production keep their dedicated job clusters\\." joined))
    (should (string-match-p "First sentence\\.  \nSecond line stays" joined))
    (should (string-match-p "Intro:  \n- item continues here" joined))
    (should (string-match-p "wrapped in three parts" joined))
    (let ((shown (workbench-delivery--markdown-text joined)))
      (should-not (string-match-p "keep\n" shown)))))

(defun test-delivery--families (&rest keys)
  "Return a complete Stories read in which each of KEYS is a Feature with no children."
  (list :state 'complete
        :rows (mapcar (lambda (key) (list :key key :type "Feature" :summary (concat "T " key))) keys)))

(defun test-delivery--held (&rest entries)
  "Return synthetic assigned Features from ENTRIES of (KEY ACCOUNT STATUS)."
  (cl-loop for (key account status) in entries
           collect (list :key key :account-id account :status status :type "Feature"
                         :summary (concat "T " key))))

(ert-deftest delivery/only-features-in-progress-in-this-project-count ()
  (test-delivery--work
    (let* ((workbench-jira-status-wip "In Progress")
           (workbench-delivery-feature-types '("Feature"))
           (plan (workbench-delivery--change (workbench-test-delivery-plan) 'feature "C" nil))
           (feature-of (lambda (held id &rest families)
                         (workbench-delivery--by-id
                          (plist-get (workbench-delivery--model
                                      plan (plist-put (apply #'test-delivery--snapshot
                                                             (list :families (apply #'test-delivery--families families)))
                                                      :assigned held))
                                     :rows)
                          id)))
           (read (lambda (&rest entries)
                   (apply #'test-delivery--held entries))))
      ;; Jules (account six) has Features in Backlog and To Do, one in another project and
      ;; one In Progress here. Only the one in progress here counts.
      (let ((row (funcall feature-of
                          (funcall read '("WB-70" "six" "Backlog") '("WB-71" "six" "To Do")
                                   '("OTH-9" "six" "In Progress") '("WB-72" "six" "In Progress"))
                          "C" "WB-72")))
        (should (equal '("WB-72") (plist-get row :feature-keys)))
        (should-not (plist-get row :feature-warning))
        (should (equal "T WB-72" (plist-get (plist-get row :feature) :summary))))
      ;; Two people in one workflow each work on one: together that is two Features.
      (let ((row (funcall feature-of
                          (funcall read '("WB-80" "one" "In Progress") '("WB-81" "two" "In Progress")
                                   '("WB-82" "two" "To Do"))
                          "A" "WB-10" "WB-80" "WB-81")))
        (should (equal '("WB-10" "WB-80" "WB-81") (plist-get row :feature-keys)))
        (should (plist-get row :feature-warning)))
      ;; Exactly one Feature across the group is not a warning, and nobody else's counts.
      (let ((row (funcall feature-of (funcall read '("WB-90" "six" "In Progress") '("WB-91" "nine" "In Progress"))
                          "C" "WB-90")))
        (should (equal '("WB-90") (plist-get row :feature-keys)))
        (should-not (plist-get row :feature-warning)))
      ;; Only another project's Feature, or only idle ones, means no Feature at all.
      (let ((row (funcall feature-of (funcall read '("OTH-9" "six" "In Progress") '("WB-70" "six" "Backlog")) "C")))
        (should-not (plist-get row :feature-keys))
        (should-not (plist-get row :feature)))
      ;; Without the read, active work still links a Feature so nothing vanishes offline.
      (let* ((data (test-delivery--snapshot
                    :families (test-delivery--families "WB-70")
                    :assigned (list (list :key "WB-70" :type "Feature" :status "In Progress" :account-id "six")
                                    (list :key "OTH-1" :type "Feature" :status "In Progress" :account-id "six"))))
             (row (workbench-delivery--by-id
                   (plist-get (workbench-delivery--model plan data) :rows) "C")))
        (should (equal '("WB-70") (plist-get row :feature-keys))))
      ;; The headline count tells you how many workflows need attention.
      (let ((model (workbench-delivery--model
                    plan (plist-put (test-delivery--snapshot
                                     :families (test-delivery--families "WB-70" "WB-71"))
                                    :assigned (funcall read '("WB-70" "six" "In Progress") '("WB-71" "six" "In Progress"))))))
        (should (= 1 (plist-get model :feature-exceptions)))))))

(ert-deftest delivery/the-assigned-feature-read-asks-only-for-exact-accounts ()
  (let ((workbench-jira-project "WB") (workbench-delivery-feature-types '("Feature")) url)
    (cl-letf (((symbol-function 'workbench-delivery--api-get)
               (lambda (_job resource callback) (setq url resource) (funcall callback 'ok))))
      (workbench-delivery--api-assigned '("712020:abc" "bad id\" OR 1=1") #'ignore)
      (let ((jql (url-unhex-string url)))
        (should (string-match-p "assignee in (\"712020:abc\")" jql))
        (should (string-match-p "assignee,issuetype,parent,updated,statuscategorychangedate,subtasks" jql))
        (should (string-match-p "statusCategory = \"In Progress\"" jql))
        (should-not (string-match-p "OR 1=1" jql))
        ;; The project read covers both active Features and assigned Stories.
        (should (string-match-p "project = WB " jql)))
      (let (reply)
        (workbench-delivery--api-assigned nil (lambda (r) (setq reply r)))
        (should (eq reply 'configuration))))))

(ert-deftest delivery/a-weekend-does-not-turn-a-friday-resolution-into-todays-work ()
  (let* ((workbench-delivery-time-zone "Pacific/Kiritimati")
         (workbench-delivery-count-weekends nil)
         (friday (workbench-delivery--time "2026-12-18T09:00:00+1400"))
         (sunday (workbench-delivery--time "2026-12-20T10:00:00+1400"))
         (record (list :key "WB-1" :account-id "test" :time friday))
         (history (list :fetched friday :rows (list record record))))
    (cl-flet ((label (now)
                (let ((state (workbench-delivery--delivery-state
                              '((:id "jira:test")) (list :checked now :history history))))
                  (workbench-delivery--delivery-summary (list :delivered state)))))
      (should (equal "WB-1 resolved today" (label friday)))
      (should (equal "1 issue resolved yesterday" (label (+ friday 86400))))
      (should (equal "WB-1 resolved 2026-12-18" (label sunday)))
      (should (equal "WB-1 resolved 1 working day ago" (label (+ sunday 86400))))
      (setf (plist-get history :limited) t)
      (should (equal "Partial resolution history" (label sunday))))))

(ert-deftest delivery/a-feature-in-progress-is-the-workflows-one-item ()
  (test-delivery--work
    (let* ((workbench-jira-status-wip "In Progress")
           (workbench-delivery-feature-types '("Feature"))
           (plan (workbench-delivery--change
                  (workbench-delivery--change (workbench-test-delivery-plan) 'feature "C" nil)
                  'create "Z" "Zed"))
           (plan (workbench-delivery--change plan 'move "jira:six" "Z"))
           (wip (lambda (&rest features)
                  (let* ((held (apply #'test-delivery--held features))
                         (model (workbench-delivery--model
                                 plan (plist-put (test-delivery--snapshot
                                                  :families (test-delivery--families "WB-70" "WB-71"))
                                                 :assigned held)))
                         (row (workbench-delivery--by-id (plist-get model :rows) "Z")))
                    row))))
      ;; One Feature in progress reads 1/1. One still in To Do or Backlog reads 0/1.
      (let ((row (funcall wip '("WB-70" "six" "In Progress") '("WB-71" "six" "To Do"))))
        (should (= 1 (plist-get row :wip)))
        (should (equal "1/1" (workbench-delivery--row-wip row)))
        (should (eq 'active (plist-get row :state)))
        ;; The card names the Feature it is working on, not "unavailable".
        (should (equal "T WB-70" (workbench-delivery--outcome row))))
      (let ((row (funcall wip '("WB-70" "six" "Backlog"))))
        (should (equal "0/1" (workbench-delivery--row-wip row)))
        (should (eq 'empty (plist-get row :state))))
      ;; Two in progress is over the limit of one, which is the exception you want flagged.
      (let ((row (funcall wip '("WB-70" "six" "In Progress") '("WB-71" "six" "In Progress"))))
        (should (equal "2/1" (workbench-delivery--row-wip row)))
        (should (string-match-p "\\+1 more" (workbench-delivery--outcome row)))
        (should (> (plist-get row :wip) (plist-get (plist-get row :flow) :limit))))
      ;; All consumers, including the start gate, see one Feature slot.
      (let ((row (funcall wip '("WB-70" "six" "In Progress"))))
        (should (= 1 (plist-get row :wip)))
        (should (zerop (plist-get row :story-count))))
      ;; The team total includes it, and the workflow counts as active.
      (let* ((held (test-delivery--held '("WB-70" "six" "In Progress")))
             (model (workbench-delivery--model
                                 plan (plist-put (test-delivery--snapshot
                                                  :families (test-delivery--families "WB-70" "WB-71"))
                                                 :assigned held))))
        (should (>= (plist-get model :wip) 1))
        (should (>= (plist-get model :active) 1))))))

(ert-deftest delivery/personal-profile-does-not-resolve-a-delivery-view ()
  (let ((workbench/profile "personal") (workbench/command-centre-view 'delivery))
    (should (eq (workbench-cc--effective-view) 'ic))))

(ert-deftest delivery/moving-highlight-is-pixel-identical-to-a-full-render ()
  (test-delivery--work
    (let* ((workbench-delivery--model
            (workbench-delivery--model (workbench-test-delivery-plan) (test-delivery--snapshot)))
           (workbench-delivery--selected "A"))
      (dolist (spec '((960 645 1 85 nil) (1110 780 1 100 t) (780 644 2 85 nil)))
        (pcase-let* ((`(,width ,height ,k ,zoom ,open) spec)
                     (layout (workbench-delivery--layout (list width height k 115)
                                                         workbench-delivery--model "A" zoom open))
                     (pixels (* k k width height))
                     (partial (make-vector pixels 0))
                     (clean (make-vector pixels 0)))
          (setq workbench-delivery--selected "A")
          (workbench-delivery--paint layout partial)
          (setq workbench-delivery--selected "B")
          (workbench-delivery--paint layout partial "A")
          (workbench-delivery--paint layout clean)
          ;; Never print a multi-megabyte vector on a failure.
          (let ((same (equal partial clean))) (should same)))))))

(ert-deftest delivery/detail-late-callback-cannot-replace-a-new-request-for-same-key ()
  (test-delivery--work
    (let ((workbench-cc--buffer-name "*test-delivery*")
          (workbench-cc--latest-refresh 1)
          (draws 0) callbacks)
      (with-temp-buffer
        (let ((owner (current-buffer)))
          (setq workbench-delivery--page 'detail workbench-delivery--ticket "WB-101")
          (cl-letf (((symbol-function 'workbench-cc--owner-p) (lambda (b) (eq b owner)))
                    ((symbol-function 'workbench-async-eval)
                     (lambda (_key _form callback &rest _) (push callback callbacks)))
                    ((symbol-function 'workbench-async-cancel) #'ignore)
                    ((symbol-function 'workbench-delivery-render) (lambda () (cl-incf draws))))
            (workbench-delivery--request-detail)
            (workbench-delivery--request-detail)
            (should (= 1 (length callbacks)))
            (setq workbench-cc--latest-refresh 2)
            (workbench-delivery--request-detail)
            (should (= 2 (length callbacks)))
            (funcall (car callbacks) '(:key "WB-101" :summary "Verified" :full t :comment-state empty))
            (funcall (cadr callbacks) '(:key "WB-101" :summary "Late"))
            (should (= draws 1))
            (should (equal "Verified" (plist-get (workbench-delivery--issue workbench-cc--data
                                                                           "WB-101") :summary)))))))))

(ert-deftest delivery/background-search-cannot-downgrade-an-open-ticket ()
  (let* ((stamp "2026-01-01T12:00:00Z")
         (prior (list :key "WB-10" :updated stamp :full t :description "Original" :comment-state 'empty))
         (search (list :key "WB-10" :updated stamp :full nil :signature (cons :wip stamp)))
         (result (workbench-delivery--preserve-evidence search prior)))
    (should (equal (plist-get result :description) "Original"))
    (should (equal (plist-get result :signature) (cons :wip stamp)))))

(ert-deftest delivery/page-boundary-is-browsable-and-does-not-imply-a-total ()
  (test-delivery--work
    (let* ((rows (cl-loop for n from 1 to 100 collect (list :key (format "WB-%d" n))))
           (data (workbench-delivery--merge nil (test-delivery--snapshot :recent rows
                                                                         :backlog rows) 1))
           (model (workbench-delivery--model (workbench-delivery--empty-plan) data)))
      (should (memq :backlog (plist-get data :limited)))
      (should (equal "100+" (workbench-delivery--count-label model :recent)))
      (should (workbench-delivery--known-p data :backlog))
      (should (= 100 (length (workbench-delivery--rows data :backlog))))
      (should (plist-get data :last-good)))))

(ert-deftest delivery/evidence-shortcuts-cannot-confirm-a-member-move ()
  (let ((workbench-delivery--page 'allocate)
        (workbench-delivery--target "B") confirmed)
    (cl-letf (((symbol-function 'workbench-delivery--confirm-allocation)
               (lambda () (setq confirmed t))))
      (should-error (workbench-delivery-value) :type 'user-error)
      (should-error (workbench-delivery-comments) :type 'user-error)
      (should-not confirmed))))

(ert-deftest delivery/a-start-requires-verified-readiness-and-a-deliberate-exception ()
  (test-delivery--work
    (let* ((workbench-delivery--plan
            (workbench-delivery--change
             (workbench-delivery--change
              (workbench-delivery--change (workbench-delivery--empty-plan) 'create "A" "X")
              'start "A" "WB-1")
             'next "A" "WB-2"))
           (workbench-delivery--selected "A")
           (workbench-cc--data (test-delivery--snapshot :wip '((:key "WB-1"))
                                                        :next '((:key "WB-2" :status "To Do"))))
           (workbench-delivery--model (workbench-delivery--model workbench-delivery--plan
                                                                   workbench-cc--data))
           (reason "") saved)
      (cl-letf (((symbol-function 'yes-or-no-p) (lambda (&rest _) t))
                ((symbol-function 'workbench-delivery--read) (lambda (&rest _) reason))
                ((symbol-function 'workbench-delivery-overview) #'ignore)
                ((symbol-function 'workbench-delivery--save) (lambda (&rest args) (setq saved args))))
        (should-error (workbench-delivery-start) :type 'user-error)
        (should-not saved)
        (setf (plist-get workbench-cc--data :evidence)
              '(("WB-2" :key "WB-2" :status "To Do" :evidence (:value "Recording" :acceptance "Pass"))))
        (should-error (workbench-delivery-start) :type 'user-error)
        (should-not saved)
        (setq reason "Dual-run cutover")
        (let ((workbench-cc--data (append '(:wip (:error "offline")) workbench-cc--data)))
          (should-error (workbench-delivery-start) :type 'user-error)
          (should-not saved))
        (workbench-delivery-start)
        (should (equal (seq-take saved 5) '(start "A" "WB-2" nil "Dual-run cutover")))
        (should (= 2 (plist-get (nth 5 saved) :wip)))))))

(ert-deftest delivery/changed-parent-does-not-reserve-the-same-story-twice ()
  (test-delivery--work
    (let* ((plan (workbench-test-delivery-plan))
           (data (test-delivery--snapshot
                  :families '(:state complete
                              :rows ((:key "WB-10" :type "Feature")
                                     (:key "WB-20" :type "Feature")
                                     (:key "WB-30" :type "Feature")
                                     (:key "WB-101" :type "Story" :parent "WB-20" :status "In Progress")))
                  :wip '((:key "WB-101") (:key "WB-102")) :done '((:key "WB-103"))))
           (model (workbench-delivery--model plan data))
           (a (car (plist-get model :rows)))
           (b (cadr (plist-get model :rows))))
      (should (= 2 (plist-get model :wip)))
      (should (plist-get a :mismatch))
      (should (equal '("WB-101") (plist-get b :conflict)))
      (should (equal "?/1" (workbench-delivery--row-wip b)))
      (should (equal "Check allocation" (workbench-delivery--row-label b)))
      (should-not (plist-get model :outside-count))
      (should (equal plan (workbench-test-delivery-plan))))))

(ert-deftest delivery/a-completion-only-appears-in-the-done-branch ()
  (test-delivery--work
    (let* ((plan (workbench-test-delivery-plan))
           (data (test-delivery--snapshot
                  :yesterday '((:key "WB-103"))
                  :families '(:state complete
                              :rows ((:key "WB-30" :type "Feature")
                                     (:key "WB-103" :parent "WB-30" :type "Story" :status "Done")
                                     (:key "WB-105" :parent "WB-30" :type "Story" :status "To Do")))))
           (row (nth 2 (plist-get (workbench-delivery--model plan data) :rows)))
           (branch (workbench-delivery--branch row)))
      (should (equal "0/1" (workbench-delivery--row-wip row)))
      (should (equal '("WB-103") (workbench-delivery--keys (cdr (assoc "Done" branch)))))
      (should-not (cdr (assoc "In progress" branch)))
      (should (equal '("WB-105") (workbench-delivery--keys (cdr (assoc "Next" branch)))))
      (setf (plist-get data :next) '(:error "offline"))
      (should-not (cdr (assoc "Next" (workbench-delivery--branch
                                      (nth 2 (plist-get (workbench-delivery--model plan data) :rows)))))))))

(ert-deftest delivery/precise-feature-versions-invalidate-same-second-changes ()
  (test-delivery--work
    (let* ((family (list :key "WB-12" :status "In Progress" :type "Story"
                         :updated "2026-04-01T12:05:00.100Z"))
           (data (test-delivery--snapshot
                  :wip '((:key "WB-12" :updated "2026-04-01 12:05:00"))
                  :families (list :state 'complete :rows (list family))))
           (stamp (workbench-delivery--signature (workbench-delivery--index data) "WB-12")))
      (setf (plist-get family :updated) "2026-04-01T12:05:00.900Z")
      (should-not (equal stamp (workbench-delivery--signature (workbench-delivery--index data) "WB-12")))
      (setf (plist-get data :done) '((:key "WB-12" :updated "2026-04-01 12:05:00")))
      (should-not (workbench-delivery--consistent-p (workbench-delivery--index data) family)))))

(ert-deftest delivery/failed-refresh-cannot-claim-an-empty-comment-thread ()
  (let* ((data '(:refresh-failed t :evidence (("WB-1" :key "WB-1" :status "Done" :comment-state empty))))
         (issue (workbench-delivery--issue data "WB-1")))
    (should (eq 'unknown (plist-get issue :state)))
    (should (equal "Comments unavailable" (workbench-delivery--comment-summary issue)))))

(ert-deftest delivery/reference-board-labels-and-counts-are-independent-of-person-names ()
  (test-delivery--work
    (let* ((workbench-jira-team-members '("Somebody"))
           (data (list :wip '((:key "WB-1" :assignee "Another")) :queues workbench-delivery--queues))
           (model (workbench-cc-canvas--model data)))
      (should (plist-get model :embedded))
      (should (= 1 (plist-get (plist-get model :wip) :team)))
      (should (string-match-p "q back" (workbench-cc-canvas--hints 115 t)))
      (should (string-match-p "q quit" (workbench-cc-canvas--hints 115))))))

(ert-deftest delivery/local-outcomes-can-be-corrected-or-cleared ()
  (test-delivery--work
    (let* ((empty (workbench-delivery--change (workbench-delivery--empty-plan) 'create "x" "X"))
           (plan (workbench-delivery--change empty 'outcome "x" "First draft"))
           (revised (workbench-delivery--change plan 'outcome "x" "Revised")))
      (should (equal "Revised" (plist-get (workbench-delivery--flow revised "x") :outcome)))
      (should (= 0 (workbench-delivery--planned-count
                    (workbench-delivery--flow (workbench-delivery--change revised 'outcome "x" nil)
                                              "x")))))))

(ert-deftest delivery/auto-layout-prefers-team-comparison-with-manual-card-override ()
  (let ((model '(:rows ((:id "A") (:id "B") (:id "C"))))
        (small '(485 590 1 53)))
    (should-not (workbench-delivery--layout small model "B" nil nil t))
    (should (workbench-delivery--layout small model "B" 85 nil t))
    (should (workbench-delivery--layout small model "B" nil nil))
    (should (workbench-delivery--layout small '(:rows ((:id "B"))) "B" nil nil t))
    (should (workbench-delivery--layout '(1276 760 2 138) model "B" nil nil t))))

(ert-deftest delivery/readiness-reports-only-verified-fresh-fields ()
  (test-delivery--work
    (let* ((fields (list :value "TBD" :acceptance "Test a sample"))
           (item (list :key "WB-1" :status "To Do" :evidence fields))
           (data (test-delivery--snapshot :next (list item) :evidence (list (cons "WB-1" item)))))
      (cl-labels ((readiness () (workbench-delivery--readiness
                                 (workbench-delivery--issue data "WB-1"))))
        (should (equal "Needs value" (readiness)))
        (should (equal "Value not recorded" (workbench-delivery--value item)))
        (let ((workbench-delivery-fields '((:value . "customfield_42"))))
          (should (equal "Inspect fields" (readiness)))
          (should (equal "Value unavailable" (workbench-delivery--value item))))
        (setf (plist-get fields :acceptance) "None")
        (should (equal "Needs both" (readiness)))
        (setf (plist-get fields :value) "A single statement")
        (should (equal "Needs criteria" (readiness)))
        (setf (plist-get fields :acceptance) "Test a sample")
        (should (equal "Prepared" (readiness)))
        (setf (plist-get data :checked) 0)
        (should (equal "Refresh" (readiness)))))))

(ert-deftest delivery/evidence-markers-do-not-promote-links-or-create-statuses ()
  (let ((issue (list :state 'active :pace '(:kind story :band violation :days 3) :related '((:relation "depends on"))
                     :evidence '(:dependency "None"))))
    (should (equal "Violation  ·  3d" (workbench-delivery--marker issue)))
    (setf (plist-get issue :evidence) '(:dependency "Ask Data Services" :decision "Confirm scope"))
    (should (string-match-p "Decision note" (workbench-delivery--marker issue)))
    (should (equal "Ask Data Services" (workbench-delivery--note issue :dependency)))
    (should (eq (plist-get issue :state) 'active))
    (setf (plist-get issue :state) 'done)
    (should-not (workbench-delivery--note issue :decision))))

(ert-deftest delivery/ticket-context-uses-explicit-keys-then-parent-and-never-rank-alone ()
  (let ((workbench-delivery--model
         '(:rows ((:id "A" :candidates ((:key "WB-5"))
                    :feature (:left ((:key "WB-2")) :doing ((:key "WB-3"))))
                   (:id "B" :flow (:items ("WB-3") :next "WB-4"))))))
    (should (equal "A" (workbench-delivery--owner "WB-2")))
    (should (equal "B" (workbench-delivery--owner "WB-3")))
    (should (equal "B" (workbench-delivery--owner "WB-4")))
    (should-not (workbench-delivery--owner "WB-5"))))

(ert-deftest delivery/partial-search-retains-verified-original-at-the-same-revision ()
  (let* ((time "2026-01-01T01:00:00Z")
         (full (list :key "WB-1" :updated time :comment-state 'verified
                     :comments '((:body "Actual text")) :description "Source" :full t))
         (search (list :key "WB-1" :updated time :comment-state 'unavailable))
         (saved (workbench-delivery--preserve-evidence search full)))
    (should (eq (plist-get saved :comment-state) 'verified))
    (should (equal "Source" (plist-get saved :description)))))

(ert-deftest delivery/removed-child-keeps-parent-and-visible-evidence-in-both-trees ()
  (test-delivery--work
    (let* ((a '(:id "A" :flow (:id "A" :name "Reporting" :limit 1) :state empty :wip 0))
           (b '(:id "B" :flow (:id "B" :name "Ingestion" :limit 1 :exception "Joint cutover")
                :state active :wip 2
                :focus (:key "WB-3" :state active :pace (:kind story :band violation :days 3)
                        :evidence (:dependency "Platform access"))))
           (model (list :name "Team" :rows (list a b) :freshness "Updated" :wip 2
                        :active 1 :team-limit 3)))
      (dolist (width '(50 140))
        (with-temp-buffer
          (let ((workbench-delivery--page 'overview)
                (workbench-delivery--selected "B")
                (workbench-delivery--target '("B" . "WB-9"))
                (workbench-delivery--expanded t)
                (workbench-delivery--model model))
            (cl-letf (((symbol-function 'window-body-width) (lambda (&rest _) width)))
              (workbench-delivery--render-text (selected-window)))
            (should (equal "B" (workbench-delivery--selection)))
            (should (equal "B" (get-text-property (point) 'delivery-row)))
            (should (equal "WB-3" (workbench-delivery--key)))
            (dolist (s '("Dependency" "Violation" "Joint cutover" "2/1"))
              (should (string-match-p (regexp-quote s) (buffer-string))))))))))

(ert-deftest delivery/a-nomination-that-left-the-queue-does-not-hide-the-remaining-stories ()
  (test-delivery--work
    (let* ((plan (workbench-delivery--change
                  (workbench-delivery--change (workbench-delivery--empty-plan) 'create "A" "One")
                  'next "A" "WB-1"))
           (data (test-delivery--snapshot :wip '((:key "WB-1"))
                                         :next '((:key "WB-2" :status "To Do" :summary "First")
                                                 (:key "WB-3" :status "To Do" :summary "Second"))))
           (row (car (plist-get (workbench-delivery--model plan data) :rows))))
      (should (equal "First" (workbench-delivery--next-label row)))
      (should (equal '("WB-2" "WB-3") (workbench-delivery--keys (plist-get row :candidates))))
      (should (equal "WB-1" (plist-get row :previous-choice)))
      (should (equal "WB-1" (plist-get (workbench-delivery--flow plan "A") :next)))
      (should-not (plist-get row :next))
      (should-not (plist-get row :items)))))

(ert-deftest delivery/find-includes-date-only-results-without-making-them-planning-options ()
  (test-delivery--work
    (let ((workbench-cc--data
           (test-delivery--snapshot :wip '((:key "WB-1" :summary "Current")
                                           (:key "WB-5" :type "Feature"))
                                    :backlog '((:key "WB-2"))
                                    :due '((:key "WB-1") (:key "WB-3"))
                                    :recent '((:key "WB-4")) :yesterday '((:key "WB-4"))
                                    :evidence '(("WB-6" :key "WB-6" :status "Done")))))
      (should (equal '("WB-1" "WB-2" "WB-3" "WB-4" "WB-5" "WB-6")
                     (mapcar #'cdr (workbench-delivery--issue-options))))
      (should (equal '(("WB-1  Current" . "WB-1")) (workbench-delivery--issue-options t))))))

(provide 'test-delivery)
(ert-deftest delivery/local-bindings-cannot-redirect-plan-or-switch-persona ()
  (test-delivery--work
    (let ((path (workbench-delivery--path)))
      (with-temp-buffer
        (setq-local workbench-jira-project "XX" workbench-jira-team-id "local"
                    workbench-delivery-state-directory "/tmp/other-workbench-state")
        (should (equal path (workbench-delivery--path)))
        (setq-local workbench/profile "personal")
        (should-error (workbench-delivery--path) :type 'user-error)))))

;;; test-delivery.el ends here
