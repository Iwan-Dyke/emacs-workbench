;;; chiasmus-viewport.el --- Per-popup map cameras and gestures -*- lexical-binding: t; -*-

(require 'workbench-chiasmus-layout
         (expand-file-name "chiasmus-layout" (file-name-directory (macroexp-file-name))))
(require 'workbench-chiasmus-file
         (expand-file-name "chiasmus-file" (file-name-directory (macroexp-file-name))))

(cl-defstruct workbench-graph-view layout camera all inspection target cards facts area)
(defvar-local workbench-graph--display nil "Hit regions and geometry of the current view.")
(defvar-local workbench-graph--views nil "Views by level. A nil camera fits the entire layout.")
(defvar-local workbench-graph--pinch nil)
(defvar-local workbench-graph--dwell nil "Pending (card . timer) for this popup only.")

(defun workbench-graph-cancel-dwell ()
  (when workbench-graph--dwell
    (cancel-timer (cdr workbench-graph--dwell))
    (setq workbench-graph--dwell nil)))

(defun workbench-graph-track-cards (enabled)
  "Discard pending pointer work when the display changes."
  (workbench-graph-cancel-dwell)
  (if enabled (setq-local track-mouse t) (kill-local-variable 'track-mouse)))

(defun workbench-graph-hover (pos paint)
  "Call PAINT once when the pointer rests on a new card at POS.
The code panel keeps its current content while the pointer is over it.
Never transfer a delayed event to a different view, window or frame."
  (let* ((view workbench-graph--display)
         (buffer (current-buffer)) (window (selected-window))
         (hit (when (and (eq window (posn-window pos)) (posn-image pos))
                (workbench-graph-hit pos)))
         (shown (plist-get view :hover))
         (card (cond ((eq hit 'preview) shown)
                     ((eq (car-safe hit) :card) hit))))
    (unless (and workbench-graph--dwell (equal card (car workbench-graph--dwell)))
      (workbench-graph-cancel-dwell)
      (unless (equal card shown)
        (setq workbench-graph--dwell
              (cons card
                    (run-at-time
                     0.11 nil
                     (lambda ()
                       (when (buffer-live-p buffer)
                         (with-current-buffer buffer
                           (setq workbench-graph--dwell nil)
                           (when (and (eq view workbench-graph--display)
                                      (eq window (selected-window))
                                      (eq buffer (window-buffer window)))
                             (funcall paint card))))))))))))

(defun workbench-graph-reset-views ()
  (setq workbench-graph--views nil workbench-graph--pinch nil))

(defun workbench-graph--visible-p (box camera w h)
  (pcase-let ((`(,x ,y ,bw ,bh) box)
              (`[,cx ,cy ,z] camera))
    (and (<= (* z (+ (abs (- cx (+ x (/ bw 2)))) (/ bw 2))) (/ w 2))
         (<= (* z (+ (abs (- cy (+ y (/ bh 2)))) (/ bh 2))) (/ h 2)))))

(defun workbench-graph-reveal (level)
  "Ask LEVEL to reveal even the same node after an explicit search."
  (when-let* ((state (alist-get level workbench-graph--views)))
    (setf (workbench-graph-view-target state) nil)))

(defun workbench-graph-visible-items (view)
  "List the visible nodes of VIEW in reading order, including clipped labels."
  (pcase-let* ((layout (or (plist-get view :layout) (user-error "Use m for the map")))
               (`[,cx ,cy ,z] (plist-get view :camera))
               (`(,_ ,_ ,w ,h) (plist-get view :area))
               (dx (/ w 2.0 z)) (dy (/ h 2.0 z)) (visible nil))
    (maphash
     (lambda (item box)
       (pcase-let ((`(,x ,y ,width ,height) box))
         (when (and (< x (+ cx dx)) (> (+ x width) (- cx dx))
                    (< y (+ cy dy)) (> (+ y height) (- cy dy)))
           (push (cons (+ (* y (workbench-graph-layout-width layout)) x) item) visible))))
     (workbench-graph-layout-boxes layout))
    (mapcar #'cdr (sort visible :key #'car))))

(defun workbench-graph--flow-view (page area old)
  "Reuse geometry until the open set changes. Preserve manual zoom on expand."
  (let ((cards (plist-get page :items)))
    (if (and old (eq cards (workbench-graph-view-cards old))) old
      (let* ((plan (if (plist-get page :solo)
                       (workbench-graph-path-layout page) (workbench-graph-flow-layout page)))
             (card (plist-get page :column)) (w (nth 2 area)) (h (nth 3 area))
             (prev (and old (workbench-graph-view-layout old)))
             (cam (and old (workbench-graph-view-camera old)))
             (anchor (and cam (not (plist-get page :solo))
                          (eq (car cards) (car (workbench-graph-view-cards old)))
                          (gethash card (workbench-graph-layout-boxes prev))))
             (box (gethash card (workbench-graph-layout-boxes plan)))
             (camera (when anchor
                       (vector (+ (aref cam 0) (- (car box) (car anchor)))
                               (+ (aref cam 1) (- (cadr box) (cadr anchor))) (aref cam 2)))))
        (make-workbench-graph-view
         :layout plan :cards cards
         :camera (or camera (when (< (aref (workbench-graph-camera plan w h nil) 2) .82)
                              (workbench-graph-frame-node plan card w h 1.0))))))))

(defun workbench-graph--file-view (page area old minimum)
  "Keep one geography across filters, rebuilding only for new evidence or files."
  (let* ((graph (plist-get page :graph)) (cards (plist-get page :items))
         (facts (workbench-graph-facts graph))
         (same (and old (eq cards (workbench-graph-view-cards old)))))
    (if (and same (eq facts (workbench-graph-view-facts old))) old
      (let ((plan (workbench-graph-definition-layout graph cards))
            (w (nth 2 area)) (h (nth 3 area)))
        (make-workbench-graph-view
         :cards cards :facts facts :layout plan
         :all (if same (workbench-graph-view-all old)
                (and (<= (length cards) 60)
                     (<= (cl-loop for (_ . n) in (plist-get page :local-totals) sum n) 45)))
         :camera (if same (workbench-graph-view-camera old)
                   (when (< (aref (workbench-graph-camera plan w h nil) 2) minimum)
                     (workbench-graph-frame-node plan (plist-get page :target) w h minimum))))))))

(defun workbench-graph-viewport (page area &optional minimum)
  "Project the same map into a Canvas or terminal AREA in logical pixels.
MINIMUM is the smallest initial scale for legible file labels."
  (let* ((level (plist-get page :level)) (files (eq level 'folder))
         (local (workbench-graph-file-map-p page))
         (graph (plist-get page :graph)) (flow (eq level 'flow))
         (target (plist-get page (if flow :column :target)))
         (state (alist-get level workbench-graph--views)))
    (when flow
      (setq state (workbench-graph--flow-view page area state))
      (setf (alist-get level workbench-graph--views) state))
    (when local
      (setq state (workbench-graph--file-view page area state (or minimum .82)))
      (setf (alist-get level workbench-graph--views) state))
    (unless state
      (let ((plan (if files (workbench-graph-file-layout graph)
                    (workbench-graph-folder-layout graph))))
        (setq state (make-workbench-graph-view
                     :layout plan
                     :camera (and files (workbench-graph-frame-node plan target (nth 2 area) (nth 3 area) 1.0))
                     :all (and (not files) (<= (length (plist-get page :items)) 70))))
        (setf (alist-get level workbench-graph--views) state)))
    (let* ((layout (workbench-graph-view-layout state))
           (link (plist-get page :relation))
           (inspection (workbench-graph-view-inspection state))
           (previous (workbench-graph-view-area state))
           (box (gethash target (workbench-graph-layout-boxes layout)))
           (w (nth 2 area)) (h (nth 3 area))
           (camera (workbench-graph-camera layout w h (workbench-graph-view-camera state))))
      ;; Follow keyboard selection and keep it visible through a resize.
      ;; Respect deliberate pans away from the selection.
      (when (and (workbench-graph-view-camera state)
                 (or (not (eq target (workbench-graph-view-target state)))
                     (and previous (not (equal area previous))
                          (workbench-graph--visible-p box camera (nth 2 previous) (nth 3 previous))))
                 (not (workbench-graph--visible-p box camera w h)))
        (setq camera (workbench-graph-frame-node layout target w h (aref camera 2)))
        (setf (workbench-graph-view-camera state) camera))
      (setf (workbench-graph-view-target state) target (workbench-graph-view-area state) area)
      ;; Inspecting a link is temporary. TAB back restores even a custom pan.
      (unless (equal link (car inspection)) (setf (workbench-graph-view-inspection state) nil))
      (list :level level :layout layout :area area :all (workbench-graph-view-all state)
            :chain (when (and local (not link) (not (workbench-graph-view-all state)))
                     (workbench-graph-file-chain graph target layout))
            :relation link
            :camera (cond ((not link) camera)
                          ((equal link (car inspection)) (workbench-graph-camera layout w h (cdr inspection)))
                          (t (workbench-graph-frame-link
                              layout (plist-get page :target) (cadr link) w h camera)))))))

(defun workbench-graph--visible-edges (page draw)
  "Skip routing file links wholly outside PAGE, even in a terminal.
Include the routing gutters and arrowheads. An edge may cross the
viewport with both cards off screen, so check the enclosing rectangle."
  (pcase-let* ((`[,cx ,cy ,z] (plist-get page :camera))
               (`(,_ ,_ ,w ,h) (plist-get page :area))
               (pad (+ 50 (/ 12.0 z)))
               (dx (+ pad (/ w 2.0 z))) (dy (+ pad (/ h 2.0 z)))
               (left (- cx dx)) (right (+ cx dx)) (top (- cy dy)) (bottom (+ cy dy)))
    (lambda (a b side kind)
      (when (and (< (min (car a) (car b)) right)
                 (> (+ (max (car a) (car b)) (nth 2 a)) left)
                 (< (min (cadr a) (cadr b)) bottom)
                 (> (+ (max (cadr a) (cadr b)) (nth 3 a)) top))
        (funcall draw a b side kind)))))

(defun workbench-graph-each-edge (page draw &optional background)
  "Call DRAW with source box, destination box, direction and evidence kind.
BACKGROUND can paint the shared strokes in bulk. Inspection isolates one link."
  (let* ((boxes (workbench-graph-layout-boxes (plist-get page :layout)))
         (target (plist-get page :target)) (link (plist-get page :relation))
         (graph (plist-get page :graph)) (out (workbench-graph-outgoing graph))
         (chain (plist-get page :chain))
         (draw (if (workbench-graph-file-map-p page) (workbench-graph--visible-edges page draw) draw)))
    (when (and (not link) (or chain (plist-get page :all)))
      (if (and background (not chain))
          (dolist (kind '(static possible observed))
            (when (and (alist-get kind (workbench-graph-totals graph))
                       (or (not (workbench-graph-filter graph)) (eq kind (workbench-graph-filter graph))))
              (funcall background (workbench-graph-context (plist-get page :layout) out graph kind) kind)))
        (maphash
         (lambda (item box)
           (unless (eq item target)
             (dolist (edge (gethash item out))
               (when (and (not (eq target (car edge))) (gethash (car edge) boxes)
                          (or (not chain) (workbench-graph-on-chain-p chain item (car edge))))
                 (dolist (group (reverse (workbench-graph-between graph item (car edge))))
                   (funcall draw box (gethash (car edge) boxes) nil (car group)))))))
         boxes)))
    (pcase-dolist (`(,side ,other ,_ ,kind) (if link (list link) (reverse (workbench-graph-relations page))))
      (let ((a (gethash target boxes)) (b (gethash other boxes)))
        (if (eq side :left) (funcall draw b a side kind) (funcall draw a b side kind))))))

(defun workbench-graph--pointer (pos)
  (when-let* ((scale (plist-get workbench-graph--display :scale)) (xy (posn-object-x-y pos)))
    (cons (/ (car xy) scale) (/ (cdr xy) scale))))

(defun workbench-graph--point-in (point box)
  "Return POINT relative to BOX, excluding its right and bottom edges."
  (when (and point box)
    (pcase-let ((`(,x ,y ,w ,h . ,_) box) (`(,a . ,b) point))
      (when (and (<= x a) (< a (+ x w)) (<= y b) (< b (+ y h)))
        (cons (- a x) (- b y))))))

(defun workbench-graph-hit (pos)
  "Resolve an image or text POS using the layout actually displayed."
  (if-let* ((xy (workbench-graph--pointer pos)))
      (cl-loop for box in (plist-get workbench-graph--display :hits)
               when (workbench-graph--point-in xy box) return (nth 4 box))
    (and (integerp (posn-point pos)) (get-text-property (posn-point pos) 'workbench-graph-item))))

(defun workbench-graph-adjust (action target &optional pos)
  "Change the visible camera only. ACTION may also be a wheel or pinch event."
  (let* ((view workbench-graph--display)
         (layout (or (plist-get view :layout) (user-error "Use m for the map")))
         (camera (plist-get view :camera))
         (area (plist-get view :area)) (w (nth 2 area)) (h (nth 3 area))
         (pointer (and pos (workbench-graph--pointer pos)))
         (xy (workbench-graph--point-in pointer area))
         (state (alist-get (plist-get view :level) workbench-graph--views))
         (next
          (pcase action
            ('fit nil)
            ('links
             (setf (workbench-graph-view-all state) (not (workbench-graph-view-all state)))
             (workbench-graph-view-camera state))
            ('centre (workbench-graph-centre layout target (max 1.0 (aref camera 2))))
            ('mini
             (let* ((mini (plist-get view :mini)) (point (workbench-graph--point-in pointer mini)))
               (when point
                 (vector (* (/ (float (car point)) (nth 2 mini)) (workbench-graph-layout-width layout))
                         (* (/ (float (cdr point)) (nth 3 mini)) (workbench-graph-layout-height layout))
                         (max 1.0 (aref camera 2))))))
            ((pred vectorp) action)
            ((pred numberp)
             (workbench-graph-zoom layout camera w h action
                                   (or (car xy) (/ w 2.0)) (or (cdr xy) (/ h 2.0))))
            (_ (workbench-graph-pan camera (* w .22 (pcase action ('west -1) ('east 1) (_ 0)))
                                    (* h .22 (pcase action ('north -1) ('south 1) (_ 0))))))))
    (when next (setq next (workbench-graph-camera layout w h next)))
    (if-let* ((link (plist-get view :relation)))
        (setf (workbench-graph-view-inspection state) (cons link next))
      (setf (workbench-graph-view-camera state) next))))

(defun workbench-graph-wheel (event)
  "Zoom at the pointer. Return non-nil when the map handled EVENT."
  (let* ((pos (event-start event))
         (z (plist-get workbench-graph--display :camera)))
    (when (and z (workbench-graph--point-in (workbench-graph--pointer pos)
                                            (plist-get workbench-graph--display :area)))
      (workbench-graph-adjust
       (pcase (event-basic-type event)
         ('pinch
          (when (or (not workbench-graph--pinch)
                    (and (zerop (nth 2 event)) (zerop (nth 3 event)) (zerop (nth 5 event))))
            (setq workbench-graph--pinch (aref z 2)))
          (/ (* workbench-graph--pinch (nth 4 event)) (aref z 2)))
         ((or 'mouse-4 'wheel-up) 1.2)
         (_ (/ 1.0 1.2))) nil pos)
      t)))

(defun workbench-graph-drag (event redraw)
  "Pan from a snapshot until release. Return nil for a click.
Ignore interrupted drags if the window, map or owning buffer was replaced."
  (let* ((pos (event-start event)) (start (posn-x-y pos))
         (owner (current-buffer)) (window (posn-window pos))
         (view workbench-graph--display) (scale (plist-get view :scale))
         (camera (plist-get view :camera)) (layout (plist-get view :layout))
         (pan (and camera (workbench-graph--point-in (workbench-graph--pointer pos)
                                                      (plist-get view :area))))
         (last 0) moved next)
    (track-mouse
      (while
          (progn
            (setq next (read-event))
            (when (and pan (eq owner (current-buffer)) (window-live-p window)
                       (eq owner (window-buffer window))
                       (eq layout (plist-get workbench-graph--display :layout))
                       (memq (event-basic-type next) '(mouse-movement mouse-1))
                       (eq window (posn-window (event-end next))))
              (let* ((end (posn-x-y (event-end next)))
                     (dx (- (car start) (car end))) (dy (- (cdr start) (cdr end))))
                (when (or moved (> (+ (abs dx) (abs dy)) 4))
                  (setq moved t)
                  (when (or (not (mouse-movement-p next)) (> (- (float-time) last) .035))
                    (workbench-graph-adjust (workbench-graph-pan camera (/ dx scale) (/ dy scale)) nil)
                    (funcall redraw)
                    (redisplay)
                    (setq last (float-time))))))
            (mouse-movement-p next))))
    (cond ((not (eq (event-basic-type next) 'mouse-1)) (push next unread-command-events) t)
          ((not (eq window (posn-window (event-end next)))) t)
          (t moved))))

(provide 'workbench-chiasmus-viewport)
;;; chiasmus-viewport.el ends here
