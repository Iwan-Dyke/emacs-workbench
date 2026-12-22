;;; test/unit/test-command-centre-canvas.el --- Tests for the Jira canvas board -*- lexical-binding: t; -*-

(require 'ert)
(require 'cl-lib)
(require 'test-helper)

(workbench-test-load-module "modules/tools/jira.el")
(workbench-test-load-module "modules/workflows/repos-data.el")
(workbench-test-load-module "modules/workflows/command-centre-data.el")
(workbench-test-load-module "modules/workflows/command-centre")

(defconst test-cc-canvas--data
  `(:time "today"
    :backlog ((:key "WB-10" :summary "Backlog item" :updated "2020-01-01 10:00:00"))
    :next ((:key "WB-11" :summary "Next item" :assignee "Ann"))
    :wip ((:key "WB-12" :summary "Active item" :assignee "Bob"
           :updated ,(format-time-string "%Y-%m-%d %H:%M:%S"))
          (:key "WB-13" :summary "Stuck item" :assignee "Cy" :updated "2020-01-01 10:00:00")
          (:key "WB-14" :summary "Third item" :assignee "Di"))
    :review (:error "Offline")
    :done ((:key "WB-15" :summary "Shipped item")))
  "Board data covering every column state.")

(ert-deftest cc-canvas/wip-state-uses-team-limit-and-absolute-maximum ()
  ;; The team aims for one item and may hold two at most.
  (should (eq (workbench-cc-canvas--wip-state nil 2) 'unknown))
  (should (eq (workbench-cc-canvas--wip-state 1 2) 'ok))
  (should (eq (workbench-cc-canvas--wip-state 2 2) 'over))
  (should (eq (workbench-cc-canvas--wip-state 3 2) 'max)))

(ert-deftest cc-canvas/model-keeps-failed-columns-without-a-count ()
  (let* ((model (workbench-cc-canvas--model test-cc-canvas--data 14 1))
         (columns (plist-get model :columns)))
    (should (equal (mapcar (lambda (c) (plist-get c :queue)) columns)
                   '(:backlog :next :wip :review :done)))
    (should (= (plist-get model :wip-count) 3))
    (should (equal (plist-get (nth 3 columns) :error) "Offline"))
    (should-not (plist-get (nth 3 columns) :count))))

(ert-deftest cc-canvas/age-colour-turns-red-after-the-stale-threshold ()
  (should (= (workbench-cc-canvas--age-colour 15 14 :wip) #xFFD9534F))
  (should-not (= (workbench-cc-canvas--age-colour 1 14 :wip) #xFFD9534F))
  (should (= (workbench-cc-canvas--age-colour 99 14 :done) #xFF2F6F5E)))

(ert-deftest cc-canvas/pixels-match-size-and-colour-the-wip-gauge ()
  (let* ((size (workbench-cc-canvas--size))
         (pixels (workbench-cc-canvas-pixels test-cc-canvas--data 14 3)))
    (should (= (length pixels) (* (car size) (cdr size))))
    (should (cl-every #'integerp pixels))
    ;; Three in progress at a maximum of three is allowed but amber.
    (should (= (aref pixels (+ (* (- (cdr size) 18) (car size)) 4)) #xFFE8A33D))
    ;; Three in progress against a maximum of two breaks the limit.
    (let ((over (workbench-cc-canvas-pixels test-cc-canvas--data 14 2)))
      (should (= (aref over (+ (* (- (cdr size) 18) (car size)) 4)) #xFFD9534F)))))

(ert-deftest cc-canvas/board-rows-list-tickets-and-flag-the-two-week-rule ()
  (let ((workbench-cc--buffer-name " *test-cc-canvas*")
        (workbench-jira-team-wip-limit 1))
    (unwind-protect
        (cl-letf (((symbol-function 'display-graphic-p) (lambda (&rest _) t))
                  ((symbol-function 'workbench-cc-canvas--image)
                   (lambda (pixels) (list 'image :type 'canvas :n (length pixels)))))
          (with-current-buffer (workbench-cc--render-jira-canvas test-cc-canvas--data)
            (let ((text (buffer-string)))
              (dolist (key '("WB-10" "WB-11" "WB-12" "WB-13" "WB-14" "WB-15"))
                (should (string-search key text)))
              (should (string-search "two-week rule" text))
              (should (string-search "Offline" text))
              (should (text-property-any (point-min) (point-max) 'display
                                         (get-text-property
                                          (text-property-not-all (point-min) (point-max)
                                                                 'display nil)
                                          'display))))
            (goto-char (point-min))
            (search-forward "WB-13")
            (should (equal (get-text-property (1- (point)) 'workbench-cc-ticket-key)
                           "WB-13"))))
      (kill-buffer (get-buffer " *test-cc-canvas*")))))

(ert-deftest cc-canvas/view-falls-back-to-team-lead-without-canvas ()
  (let ((workbench/command-centre-view 'jira-canvas))
    (cl-letf (((symbol-function 'workbench-cc-canvas-available-p) (lambda () nil)))
      (should (eq (workbench-cc--effective-view) 'team-lead)))
    (cl-letf (((symbol-function 'workbench-cc-canvas-available-p) (lambda () t)))
      (should (eq (workbench-cc--effective-view) 'jira-canvas)))))

(ert-deftest cc-canvas/availability-requires-a-graphical-frame ()
  (cl-letf (((symbol-function 'display-graphic-p) (lambda (&rest _) nil)))
    (should-not (workbench-cc-canvas-available-p))))
