;;; delivery-text-core.el --- Shared native type, fields and selectable rows -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'workbench-delivery-selection
         (expand-file-name "delivery-selection" (file-name-directory (macroexp-file-name))))
(defvar workbench-cc--data)
(defvar workbench-delivery--model)
(defvar workbench-delivery--plan-error)
(defvar-local workbench-delivery--positions nil
  "Selectable rows in this native page, indexed by stable ID.")
(defvar workbench-delivery--queues)

(declare-function workbench-delivery--pace-tone "delivery-pace")
(declare-function workbench-delivery--pace-label "delivery-pace")

(defface workbench-delivery-title
  '((t (:inherit default :weight bold :height 1.5)))
  "Native page title." :group 'workbench)
(defface workbench-delivery-heading
  '((t (:inherit font-lock-keyword-face :weight bold :height 1.05)))
  "Native section title." :group 'workbench)
(defface workbench-delivery-focus
  '((t (:inherit hl-line :extend t)))
  "Focus band on keyboard-selectable rows." :group 'workbench)
(defvar workbench-delivery--text-width 90)

(defun workbench-delivery--ink (value &optional face)
  "Return VALUE with FACE, using PACE's local alert colours."
  (propertize (format "%s" (or value "Unknown"))
              'face (pcase face
                      ('error 'workbench-delivery-violation)
                      ('warning 'workbench-delivery-warning)
                      (_ (or face 'default)))))

(defun workbench-delivery--muted (value)
  "Format secondary VALUE."
  (workbench-delivery--ink value 'shadow))

(defun workbench-delivery--keys-label (items)
  "Keep each key and label in ITEMS together, even in a small split."
  (let ((space (if (< workbench-delivery--text-width 82) "  " "    "))
        (width (- workbench-delivery--text-width (length line-prefix) 1)))
    (cl-loop for (key label) on items by #'cddr do
             (let ((hint (concat (workbench-delivery--ink key 'font-lock-keyword-face)
                                 " " (workbench-delivery--muted label))))
               (unless (bolp)
                 (insert (if (> (+ (current-column) (string-width space) (string-width hint)) width)
                             "\n" space)))
               (insert hint)))
    (insert "\n")))

(defun workbench-delivery--section (title &optional tag)
  "Insert a reading landmark TITLE and optional jump TAG."
  (insert "\n" (propertize title 'face 'workbench-delivery-heading
                            'delivery-section tag) "\n"))

(defun workbench-delivery--start-text (label title bindings)
  "Begin a page with breadcrumb LABEL, TITLE and BINDINGS."
  (insert "\n")
  (if (< workbench-delivery--text-width 82)
      (insert (workbench-delivery--ink label 'font-lock-keyword-face)
              (if (> (+ (string-width label) 30) workbench-delivery--text-width) "\n" "   ·   "))
    (insert (workbench-delivery--ink "PACE" 'font-lock-keyword-face)
            (workbench-delivery--muted (concat "   /   " label "      ·      "))))
  (insert (workbench-delivery--ink (plist-get workbench-delivery--model :freshness)
                                   (if (plist-get workbench-delivery--model :partial)
                                       'warning 'shadow))
          "\n\n" (if (and (stringp title) (not (string-empty-p title)))
                     (concat (workbench-delivery--ink title 'workbench-delivery-title) "\n")
                   ""))
  (workbench-delivery--keys-label
   (append bindings (unless (member "q" bindings) '("q" "back"))
           (unless (eq workbench-delivery--page 'overview) '("o" "overview")) '("?" "keys")))
  (when workbench-delivery--plan-error
    (insert (workbench-delivery--ink
             "\nLocal plan unavailable. M-x workbench-delivery-reload or workbench-delivery-recover\n"
             'warning)))
  (when-let* ((limits (plist-get workbench-cc--data :limited))
              (visible (seq-intersection
                        limits (pcase workbench-delivery--page
                                 ('backlog '(:backlog)) ('board workbench-delivery--queues)
                                 ((or 'ready 'queue) '(:next)) ('yesterday '(:yesterday))
                                 (_ '(:wip :due :recent))))))
    (insert (workbench-delivery--ink
             (concat "First 100 returned    "
                     (mapconcat (lambda (q) (substring (symbol-name q) 1)) visible "  ·  ")
                     "    ·    + means a lower bound\n") 'warning)))
  (when-let* ((errors (plist-get workbench-cc--data :failures)))
    (insert (workbench-delivery--ink
             (concat "Unavailable or partial    "
                     (mapconcat (lambda (q) (substring (symbol-name q) 1)) errors "  ·  ")
                     "    R retry\n") 'warning))))

(defun workbench-delivery--field (label value &optional face)
  "Insert an evidence LABEL and its unmodified VALUE with optional FACE."
  (when value
    (let* ((small (< workbench-delivery--text-width 72))
           (room (if small 16 18))
           (stacked (or (> (+ 2 (string-width label)) room)
                        (and small (> (+ room (string-width value)) workbench-delivery--text-width)))))
      (insert (workbench-delivery--ink
               (if stacked (concat label "\n  ") (format (if small "%-16s" "%-18s") label))
               (if (eq face 'error) 'error 'shadow))
              (workbench-delivery--ink value face) "\n"))))

(defun workbench-delivery--line (id &rest pieces)
  "Insert a selectable row made of PIECES with stable ID."
  (let ((start (point)))
    (insert "   ")
    (apply #'insert pieces)
    (insert "\n")
    (push (cons id start) workbench-delivery--positions)
    (add-text-properties start (point)
                         (list 'delivery-row id 'mouse-face 'highlight 'pointer 'hand))))

(defun workbench-delivery--ticket-age (ticket)
  "Return a concise working-time label for TICKET."
  (when-let* ((pace (plist-get ticket :pace)))
    (workbench-delivery--ink
     (concat "   " (workbench-delivery--pace-label pace t))
     (pcase (workbench-delivery--pace-tone pace)
       (:bad 'error) (:warn 'warning) (:active 'font-lock-keyword-face) (_ 'shadow)))))

(provide 'workbench-delivery-text-core)
;;; delivery-text-core.el ends here
