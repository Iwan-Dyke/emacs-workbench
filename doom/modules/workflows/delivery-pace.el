;;; workflows/delivery-pace.el --- Working time and delivery policy -*- lexical-binding: t; -*-

;; Features and Stories use the Jira transition. Open Tasks use creation.
;; Neither clock starts or resets on local planning, edits or comments.
(require 'calendar)
(require 'cl-lib)
(defvar workbench-delivery-story-types)
(defvar workbench-delivery-feature-types)
(declare-function workbench-delivery--time "delivery-evidence")

(defcustom workbench-delivery-time-zone nil
  "Zone for working days, issue updates and comments.
Use an IANA name matching the Jira account, or nil for Emacs local time."
  :type '(choice (const nil) string) :group 'workbench)

(defun workbench-delivery--weekdays (day)
  "Return weekdays through absolute Gregorian DAY, with day 1 a Monday."
  (+ (* 5 (floor day 7)) (min (mod day 7) 5)))

(defun workbench-delivery--working-clock (instant)
  "Map INSTANT onto a Monday to Friday wall clock, in seconds.
Absolute day 1 is Monday.  Saturday and Sunday share the following
Monday's midnight.  Two local mid-days a week apart are five days apart
even over daylight saving changes."
  (let* ((date (decode-time (seconds-to-time instant) workbench-delivery-time-zone))
         (day (1- (calendar-absolute-from-gregorian
                   (list (nth 4 date) (nth 3 date) (nth 5 date)))))
         (weekday (mod day 7)))
    (+ (* 86400 (workbench-delivery--weekdays day))
       (if (>= weekday 5) 0
         (+ (* 3600 (nth 2 date)) (* 60 (nth 1 date)) (car date)
            (- instant (floor instant)))))))

(defun workbench-delivery--working-days (start end)
  "Return fractional working days between numeric START and END, if ordered."
  (when (and (numberp start) (numberp end) (<= start end))
    (/ (- (workbench-delivery--working-clock end)
          (workbench-delivery--working-clock start)) 86400.0)))

(defun workbench-delivery--pace-band (kind days)
  "Apply the policy for KIND to unrounded weekday DAYS."
  (cond ((null days) 'unknown)
        ((eq kind 'feature)
         (cond ((> days 7) 'over-range) ((> days 5) 'in-range)
               ((>= days 3) 'on-track) (t 'early)))
        ((eq kind 'task)
         (cond ((> days 1) 'violation) ((> (* days 24) 1) 'past-target)
               (t 'on-track)))
        ((> days 2) 'violation)
        ((> days 1) 'past-target)
        (t 'on-track)))

(defun workbench-delivery--pace (issue &optional now)
  "Project ISSUE at NOW. Only exact Tasks start at creation.
Features and Stories need a verified current In Progress transition.
Never run a clock on completed work or revive one on a failed refresh."
  (let* ((type (plist-get issue :type))
         (state (plist-get issue :state))
         (kind (cond ((equal type "Task") 'task)
                     ((member type workbench-delivery-story-types) 'story)
                     ((member type workbench-delivery-feature-types) 'feature)))
         (task (eq kind 'task)))
    (when (and kind (if task (memq state '(active next backlog open)) (eq state 'active)))
      (let* ((since (if task (plist-get issue :created)
                      (or (plist-get issue :status-since) (plist-get issue :progress-since))))
             (stamp (workbench-delivery--time since))
             (created (if task stamp (workbench-delivery--time (plist-get issue :created))))
             (updated (workbench-delivery--time (plist-get issue :updated)))
             (days (and stamp (or (not created) (>= stamp created))
                        (or (not updated) (<= stamp updated))
                        (workbench-delivery--working-days stamp (or now (float-time))))))
        (list :kind kind :since (and days since) :days days
              :band (workbench-delivery--pace-band kind days))))))

(defun workbench-delivery--day-label (days)
  "Format DAYS without rounding a duration up to or across a policy boundary."
  (let ((tenths (floor (* days 10))))
    (cond ((zerop days) "0d")
          ((zerop tenths) "<0.1d")
          ((and (memq tenths '(10 20 70)) (> days (/ tenths 10.0)))
           (format ">%dd" (/ tenths 10)))
          ((zerop (% tenths 10)) (format "%dd" (/ tenths 10)))
          (t (format "%.1fd" (/ tenths 10.0))))))

(defun workbench-delivery--task-age (days)
  "Show elapsed weekday DAYS at a useful resolution for an hourly Task."
  (let ((minutes (floor (* days 1440))))
    (cond ((> days 1) (workbench-delivery--day-label days))
          ((zerop days) "0m") ((zerop minutes) "<1m")
          ((< minutes 60) (format "%dm" minutes))
          ((and (= minutes 60) (> (* days 24) 1)) ">1h")
          ((zerop (% minutes 60)) (format "%dh" (/ minutes 60)))
          (t (format "%dh %dm" (/ minutes 60) (% minutes 60))))))

(defun workbench-delivery--pace-label (pace &optional short)
  "Describe PACE in working time. SHORT is for compact cards."
  (when pace
    (let* ((days (plist-get pace :days))
           (kind (plist-get pace :kind))
           (band (plist-get pace :band))
           (task (eq kind 'task))
           (time (and days (if task (workbench-delivery--task-age days)
                             (workbench-delivery--day-label days))))
           (target (if task "1h" "1d")))
      (cond ((not days) (if task "Creation unknown" "Start unknown"))
            ((eq kind 'feature)
             (concat time (if short " / 5d" "  ·  5d target  ·  3–7d")
                     (when (eq band 'over-range) "  ·  Over range")))
            ((eq band 'violation) (concat "Violation  ·  " time))
            (short (concat time " / " target))
            (t (concat time "  ·  " (when (eq band 'past-target) "Past ") target " target"))))))

(defun workbench-delivery--pace-tone (pace)
  "Give only a genuine exception in PACE the corresponding warning tone."
  (pcase (plist-get pace :band)
    ('violation :bad)
    ((or 'over-range 'past-target) :warn)
    ((or 'unknown 'nil) :muted)
    (_ :active)))

(provide 'workbench-delivery-pace)
;;; delivery-pace.el ends here
