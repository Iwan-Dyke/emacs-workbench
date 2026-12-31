;;; test-delivery-evidence.el --- Ticket extraction, history and refresh safety -*- lexical-binding: t; -*-

(require 'delivery-test-helper)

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

(ert-deftest delivery/assigned-cli-never-relabels-conflicting-jira-evidence ()
  (let* ((workbench/profile "work") (workbench-jira-project "WB")
         (workbench-jira-status-wip "In Progress")
         (row '(:key "WB-1" :status "In Progress" :type "Story"))
         (page (vector row)))
    (cl-letf (((symbol-function 'workbench-delivery--worker-search) (lambda (&rest _) 'configuration))
              ((symbol-function 'workbench-delivery--raw) (lambda (&rest _) page)))
      ;; A legacy projection may omit the id. Only its exact, single-account
      ;; query can supply the missing evidence, without changing the source.
      (should (equal "one" (plist-get (car (workbench-delivery--assigned '("one"))) :account-id)))
      (should-not (plist-member row :account-id))
      (dolist (conflict '((:account-id "two") (:key "OTHER-1") (:category "done")
                          (:status "Done") (:type nil)))
        (setq page (vector row (append conflict row)))
        (should (workbench-jira-error-p (workbench-delivery--assigned '("one"))))))))

(ert-deftest delivery/assigned-fallback-cannot-bypass-profile-project-or-request-limits ()
  (let ((workbench/profile "work") (workbench-jira-project "WB"))
    (cl-letf (((symbol-function 'workbench-delivery--worker-search)
               (lambda (&rest _) (ert-fail "Unexpected worker query")))
              ((symbol-function 'workbench-delivery--raw)
               (lambda (&rest _) (ert-fail "Unexpected CLI fallback"))))
      (let ((workbench/profile "personal"))
        (with-temp-buffer
          (setq-local workbench/profile "work")
          (should-not (workbench-delivery--assigned '("one")))
          (should-not (workbench-delivery--open-tasks nil '("WB-1") nil))))
      (let ((workbench-jira-project "WB&other"))
        (should (workbench-jira-error-p (workbench-delivery--assigned '("one")))))
      (should (workbench-jira-error-p
               (workbench-delivery--assigned (mapcar #'number-to-string (number-sequence 1 31))))))))

(ert-deftest delivery/assigned-distinguishes-full-unconfirmed-pages-and-never-retries-denials ()
  (let* ((workbench/profile "work") (workbench-jira-project "WB")
         (page (make-hash-table :test 'equal))
         (ids '("one" "one")) (reply page))
    (puthash "issues"
             (vconcat (cl-loop for n from 1 to 100 collect
                               (test-delivery--read
                                (format (concat "{\"key\":\"WB-%s\",\"fields\":{"
                                                "\"issuetype\":{\"name\":\"Story\"},"
                                                "\"assignee\":{\"accountId\":\"one\"},"
                                                "\"status\":{\"statusCategory\":{\"key\":\"indeterminate\"}}}}")
                                        n))))
             page)
    (cl-letf (((symbol-function 'workbench-delivery--worker-search)
               (lambda (_reader accounts) (should (equal accounts '("one"))) reply))
              ((symbol-function 'workbench-delivery--raw)
               (lambda (&rest _) (ert-fail "Unexpected CLI retry"))))
      (should (workbench-jira-error-p (workbench-delivery--assigned ids)))
      (puthash "isLast" t page)
      (should (= 100 (length (workbench-delivery--assigned ids))))
      (puthash "nextPageToken" "more" page)
      (should (workbench-jira-error-p (workbench-delivery--assigned ids)))
      (dolist (failure '(rate permission credentials network))
        (setq reply failure)
        (should (workbench-jira-error-p (workbench-delivery--assigned ids))))
      (should (equal ids '("one" "one"))))))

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
    (should (equal "1d ago" (workbench-delivery--age-label "1970-01-01T00:00:00Z")))
    (should (equal "23h ago" (workbench-delivery--age-label "1970-01-01T00:00:01Z")))
    (should (equal "1m ago" (workbench-delivery--age-label "1970-01-01T23:59:00Z")))
    (should (equal "now" (workbench-delivery--age-label "1970-01-01T23:59:01Z")))
    (should (equal "unknown" (workbench-delivery--age-label "unavailable")))
    (should (equal "unknown" (workbench-delivery--age-label "2027-01-01T00:00:00Z")))))

(ert-deftest delivery/ambiguous-or-incomplete-changelog-does-not-start-a-pace-clock ()
  (let ((change "{\"created\":\"2026-12-01T09:00:00Z\",
                   \"items\":[{\"field\":\"status\",\"toString\":\"In Progress\"}]}"))
    (dolist (other '("null" "{\"created\":\"2026-12-02T09:00:00Z\"}"
                     "{\"items\":[{}]}"
                     "{\"created\":\"2026-12-01T09:00:00Z\",
                       \"items\":[{\"field\":\"status\",\"toString\":\"Done\"}]}"))
      (let* ((log (format "{\"changelog\":{\"total\":2,\"histories\":[%s,%s]}}" change other))
             (since (workbench-delivery--status-since (test-delivery--read log) "In Progress")))
        (should-not since)))))

(ert-deftest delivery/only-distinct-history-events-can-establish-status-time ()
  (let* ((date "2026-05-01T12:00:00Z")
         (issue (test-delivery--read
                 "{\"changelog\":{\"total\":2,\"histories\":[
                   {\"id\":\"7\",\"created\":\"2026-05-01T12:00:00Z\",
                    \"items\":[{\"field\":\"status\",\"toString\":\"In Progress\"}]},
                   {\"id\":\"7\",\"created\":\"2026-05-02T12:00:00Z\",
                    \"items\":[{\"field\":\"summary\"}]}]}}"))
         (last (aref (gethash "histories" (gethash "changelog" issue)) 1)))
    (dolist (id '("7" 7 nil " " ["bad"]))
      (puthash "id" id last)
      (should-not (workbench-delivery--status-since issue "In Progress")))
    (puthash "id" 8 last)
    (should (equal date (workbench-delivery--status-since issue "In Progress")))))

(ert-deftest delivery/collector-uses-one-feature-scope-and-the-configured-rank ()
  (test-delivery--work
    (let ((workbench-delivery-queue-order "customfield_123") calls)
      (cl-letf (((symbol-function 'workbench-delivery--assigned)
                 (lambda (_) '((:key "WB-1" :type "Feature") (:key "WB-2" :type "Feature"))))
                ((symbol-function 'workbench-cc--collect-jira-canvas)
                 (lambda (next _) (list :next (funcall next))))
                ((symbol-function 'workbench-jira--list)
                 (lambda (_fields args) (push args calls) nil))
                ((symbol-function 'workbench-delivery--raw)
                 (lambda (args &optional _kind)
                   (push args calls)
                   (if (member "customfield_123" args)
                       [(:key "WB-1" :type "Feature") (:key "WB-2" :type "Feature")]
                     []))))
        (workbench-delivery--collect nil nil nil '("WB-1"))
        (should (= 2 (cl-count "customfield_123" calls :test #'equal
                               :key (lambda (args) (cadr (member "--order-by" args))))))
        (let ((queries (mapcar (lambda (args) (cadr (member "--jql" args))) calls)))
          (should (member "(key in (WB-1,WB-2) OR parent in (WB-1,WB-2))" queries))
          (should (seq-some (lambda (query)
                              (and (string-search "resolved >= startOfDay" query)
                                   (string-search "parent in (WB-1,WB-2)" query)))
                            queries)))))))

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
        (setq result (workbench-delivery--families '("WB-1") "Rank" #'workbench-delivery--raw)))
      (should (= 2 calls))
      (should (= 100 (length (plist-get result :rows))))
      (should (eq 'partial (plist-get result :state)))
      (should-not (plist-get (workbench-delivery--feature "WB-1" (list :families result))
                             :complete)))))

(ert-deftest delivery/embedded-links-survive-plain-and-formatted-evidence ()
  (let ((doc (test-delivery--read
              "{\"type\":\"doc\",\"content\":[
               {\"type\":\"embedCard\",\"attrs\":{\"url\":\"https://example.invalid/embedded\"}},
               {\"type\":\"blockCard\",\"attrs\":{\"url\":\"https://example.invalid/block\"}},
               {\"type\":\"paragraph\",\"content\":[
                 {\"type\":\"inlineCard\",\"attrs\":{\"url\":\"https://example.invalid/inline\"}}]}]}")))
    (dolist (text (list (workbench-delivery--markdown doc) (workbench-delivery--plain doc)))
      (should (equal '("https://example.invalid/embedded" "https://example.invalid/block"
                       "https://example.invalid/inline")
                     (split-string text "\n+" t))))))

(ert-deftest delivery/malformed-marks-do-not-hide-neighbouring-evidence ()
  (let* ((doc (test-delivery--read
               "{\"type\":\"doc\",\"content\":[
                 {\"type\":\"paragraph\",\"content\":[
                   {\"type\":\"text\",\"text\":\"Keep \",\"marks\":[null]},
                   {\"type\":\"text\",\"text\":\" \",\"marks\":[{\"type\":\"strong\"}]},
                   {\"type\":\"text\",\"text\":\"this\",\"marks\":[
                     {\"type\":\"em\"},{\"type\":\"strong\"},{\"type\":\"em\"},
                     {\"type\":\"code\"},{\"type\":\"link\",\"attrs\":false}]},
                   {\"type\":\"mention\",\"attrs\":{\"text\":false}},
                   {\"type\":\"text\",\"text\":\" too\"}]}]}")))
    (should (equal "Keep  ***`this`***@someone too" (workbench-delivery--markdown doc)))))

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
         '(:rows ((:id "A" :feature-keys ("WB-1") :candidates ((:key "WB-5"))
                    :feature (:left ((:key "WB-2")) :doing ((:key "WB-3"))))
                   (:id "B" :flow (:items ("WB-3") :next "WB-4"))))))
    (should (equal "A" (workbench-delivery--owner "WB-2")))
    (should (equal "A" (workbench-delivery--owner "WB-6" "WB-1")))
    (should (equal "B" (workbench-delivery--owner "WB-3" "WB-1")))
    (should (equal "B" (workbench-delivery--owner "WB-4")))
    (should-not (workbench-delivery--owner "WB-5"))))

(ert-deftest delivery/evidence-keeps-the-previous-workflows-purpose-out-of-unowned-tickets ()
  (with-temp-buffer
    (test-delivery--work
      (let* ((row '(:id "A" :flow (:name "Selected" :intent "Selected purpose")
                    :tickets ((:key "WB-5" :also-assigned t))))
             (workbench-delivery--ticket "WB-5")
             (workbench-delivery--model (list :rows (list row) :freshness "Offline")))
        (workbench-delivery--detail-text row)
        (should (string-match-p "ISSUE EVIDENCE" (buffer-string)))
        (should (string-match-p "Summary unavailable" (buffer-string)))
        (should-not (string-match-p "Selected purpose" (buffer-string)))))))

(ert-deftest delivery/partial-search-retains-verified-original-at-the-same-revision ()
  (let* ((time "2026-01-01T01:00:00Z")
         (full (list :key "WB-1" :updated time :comment-state 'verified
                     :comments '((:body "Actual text")) :description "Source" :full t))
         (search (list :key "WB-1" :updated time :comment-state 'unavailable))
         (saved (workbench-delivery--preserve-evidence search full)))
    (should (eq (plist-get saved :comment-state) 'verified))
    (should (equal "Source" (plist-get saved :description)))))

;;; test-delivery-evidence.el ends here
