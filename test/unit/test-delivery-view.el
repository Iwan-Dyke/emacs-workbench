;;; test-delivery-view.el --- Text and Canvas layout and selection -*- lexical-binding: t; -*-

(require 'delivery-test-helper)

(ert-deftest delivery/native-help-and-selection-load-without-a-running-dashboard ()
  (workbench-test-fresh-emacs
   '(progn
      (workbench-test-load-module "modules/workflows/delivery-text")
      (with-temp-buffer
        (setq-local workbench-cc--data nil workbench-delivery--plan-error nil
                    workbench-delivery--model '(:freshness "Offline" :rows ((:id "A") (:id "B")))
                    workbench-delivery--selected "B" workbench-delivery--page 'help)
        (workbench-delivery--help-text)
        (should (string-search "Delivery keys" (buffer-string)))
        (should (equal "B" (plist-get (workbench-delivery--row) :id))))
      (should (workbench-delivery--type-violation-p '(:type "Spike")))
      (should-not (workbench-delivery--type-violation-p '(:type "Bug")))
      (should-not (workbench-delivery--type-violation-p '(:type "Story")))
      (dolist (feature '(workbench-delivery-session workbench-delivery-data workbench-jira
                         workbench-delivery-report
                         workbench-delivery-canvas workbench-canvas-draw))
        (should-not (featurep feature))))))

(ert-deftest delivery/only-confirmed-breaches-highlight-native-counts-and-ticket-ages ()
  (let ((workbench-delivery--plan-error nil)
        (workbench-delivery--model '(:name "Team" :active 1 :wip 1 :team-limit 2
                                     :violations ((:key "WB-1")) :unknown-starts t
                                     :task-violations nil :task-unknown t)))
    (dolist (width '(46 120))
      (with-temp-buffer
        (let ((workbench-delivery--text-width width))
          (if (< width 72)
              (workbench-delivery--compact-tree workbench-delivery--model nil)
            (workbench-delivery--tree-text)))
        (goto-char (point-min))
        (search-forward "1+")
        (should (eq 'workbench-delivery-violation (get-text-property (1- (point)) 'face)))
        (search-forward "—")
        (should-not (eq 'workbench-delivery-violation (get-text-property (1- (point)) 'face))))))
  (pcase-dolist (`(,band ,face) '((violation workbench-delivery-violation)
                                  (past-target workbench-delivery-warning)
                                  (on-track font-lock-keyword-face)
                                  (unknown shadow)))
    (let* ((days (pcase band ('violation 3) ('past-target 2) ('on-track 1)))
           (pace (list :kind 'story :band band :days days))
           (label (workbench-delivery--ticket-age (list :pace pace))))
      (should (eq face (get-text-property 0 'face label))))))

(ert-deftest delivery/header-tones-describe-the-visible-notice-only ()
  (let ((model '(:type-violations ((:type "Spike")))))
    (should (eq :bad (cdr (workbench-delivery--header-notice model nil))))
    (should (eq :warn (cdr (workbench-delivery--header-notice model t))))
    (should (eq :muted (cdr (workbench-delivery--header-notice nil nil))))))

(ert-deftest delivery/other-themes-keep-their-palette-when-pace-has-no-override ()
  (let ((palette (workbench-canvas-palette)))
    (should (equal palette (workbench-delivery--palette)))
    (should (eq 'error (face-attribute 'workbench-delivery-violation :inherit)))
    (should (eq 'warning (face-attribute 'workbench-delivery-warning :inherit)))))

(ert-deftest delivery/card-footer-is-data-and-click-routes-through-the-input-layer ()
  (with-temp-buffer
    (dolist (expanded '(nil t))
      (let* ((workbench-delivery--canvas
              (workbench-delivery--layout '(1280 960 1 120) '(:rows ((:id "A"))) "A" 100 expanded))
             (hit (car (plist-get workbench-delivery--canvas :hits)))
             (expected (if expanded :workflow :signals)) action)
        (should (eq (car hit) expected))
        (cl-letf (((symbol-function 'posn-object-x-y)
                   (lambda (_) (cons (nth 1 hit) (nth 2 hit))))
                  ((symbol-function 'workbench-delivery-signals) (lambda () (setq action :signals)))
                  ((symbol-function 'workbench-delivery-workflow) (lambda () (setq action :workflow))))
          (workbench-delivery-click '(mouse-1 (nil nil nil)))
          (should (eq action expected)))))))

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
         (colours (workbench-canvas-palette)) (k 1) (width 900)
         (fonts (workbench-canvas-fonts k 100))
         (issue (list :key "WB-1" :type "Story" :status "Done" :priority "Highest"
                      :summary "A title" :assignee "Mina Jones"
                      :created "2026-12-01T10:00:00.000+0000" :updated "2026-12-22T10:00:00.000+0000"))
         (plain (workbench-delivery--hero-layout issue nil width fonts k))
         (feature (list :complete t :total 10 :done (make-list 4 nil) :doing (make-list 2 nil)))
         (rich (workbench-delivery--hero-layout issue feature width fonts k))
         (long (workbench-delivery--hero-layout
                (plist-put (copy-sequence issue) :summary (mapconcat #'identity (make-list 40 "wordy") " "))
                nil width fonts k)))
    ;; A Feature's bar adds a row, and a long title takes a second line.
    (should (> (plist-get rich :height) (plist-get plain :height)))
    (should (> (plist-get long :height) (plist-get plain :height)))
    (let* ((h (plist-get plain :height)) (surface (workbench-canvas-make-surface width h (plist-get colours :bg)))
           (brush (workbench-canvas-make-brush :surface surface :colours colours :fonts fonts :scale k))
           (vec (workbench-canvas-surface-vec surface)))
      (workbench-delivery--paint-hero brush issue nil plain)
      ;; The status pill sits in the top row at the right. It once drew at the bottom.
      (should-not (cl-loop for x from (- width 110) to (- width 30) never
                           (cl-loop for y from 20 to 40 thereis (/= (aref vec (+ x (* y width))) (aref vec 5)))))
      (should (< h 260)))))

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

(ert-deftest delivery/reference-board-labels-and-counts-are-independent-of-person-names ()
  (test-delivery--work
    (let* ((workbench-jira-team-members '("Somebody"))
           (data (list :wip '((:key "WB-1" :assignee "Another")) :queues workbench-delivery--queues))
           (model (workbench-cc-canvas--model data)))
      (should (plist-get model :embedded))
      (should (= 1 (plist-get (plist-get model :wip) :team)))
      (should (string-match-p "q back" (workbench-cc-canvas--hints 115 t)))
      (should (string-match-p "q quit" (workbench-cc-canvas--hints 115))))))

(ert-deftest delivery/auto-layout-prefers-team-comparison-with-manual-card-override ()
  (let ((model '(:rows ((:id "A") (:id "B") (:id "C"))))
        (small '(485 590 1 53)))
    (should-not (workbench-delivery--layout small model "B" nil nil t))
    (should (workbench-delivery--layout small model "B" 85 nil t))
    (should (workbench-delivery--layout small model "B" nil nil))
    (should (workbench-delivery--layout small '(:rows ((:id "B"))) "B" nil nil t))
    (should (workbench-delivery--layout '(1276 760 2 138) model "B" nil nil t))))

(defun test-delivery--row-views (row)
  "Read ROW through both native layouts and the Canvas drawing commands."
  (let (labels)
    (cl-letf (((symbol-function 'workbench-canvas-box) #'ignore)
              ((symbol-function 'workbench-canvas-label-at)
               (lambda (_brush _font text &rest _) (push text labels))))
      (workbench-delivery--paint-row nil row nil '(0 0 1080 150) nil nil))
    (cons (string-join (nreverse labels) "\n")
          (mapcar (lambda (width)
                    (with-temp-buffer
                      (let ((workbench-delivery--text-width width)
                            (workbench-delivery--positions nil))
                        (if (< width 80) (workbench-delivery--compact-row row)
                          (workbench-delivery--tree-row row))
                        (buffer-string))))
                  '(48 124)))))

(ert-deftest delivery/all-overviews-flag-a-changed-parent-and-displaced-choice ()
  (test-flow--scenario
    (setq workbench-delivery--plan (workbench-delivery--change workbench-delivery--plan 'next "A" "WB-199")
          workbench-cc--data (test-flow--data (test-flow--story "WB-101" "In Progress" "WB-20")
                                             (test-flow--story "WB-110" "To Do")))
    (refresh-model)
    (let ((row (workbench-delivery--row)))
      (should (plist-get row :mismatch))
      (should (equal "WB-110" (workbench-delivery--next-label row)))
      (dolist (view (test-delivery--row-views row))
        (should (string-match-p "Check choice +WB-199" view))
        (should (string-search "Check Feature link" view))))))

(ert-deftest delivery/urgent-story-summary-and-comment-refer-to-the-same-ticket ()
  (test-flow--scenario
    (setq workbench-cc--data
          (test-flow--data
           (test-flow--story "WB-101" "In Progress")
           (append '(:summary "Resolve drift" :progress-since "2020-01-01T10:00:00Z"
                     :comment-state verified :latest (:author "Alex" :created "2020-01-03T14:00:00Z"))
                   (test-flow--story "WB-112" "In Progress"))))
    (refresh-model)
    (let ((row (workbench-delivery--row)))
      (should (equal "WB-112" (plist-get (car (plist-get row :tickets)) :key)))
      (dolist (view (test-delivery--row-views row))
        (should (string-search "Alex" view))
        (should (string-search "Resolve drift" view))))))

;;; test-delivery-view.el ends here
