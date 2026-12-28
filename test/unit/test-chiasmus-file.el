;;; test-chiasmus-file.el --- The definition graph within one file -*- lexical-binding:t; -*-

(require 'test-helper)
(workbench-test-load-module "modules/workflows/chiasmus")

(defun workbench-test-local-file ()
  ;; Two local definitions named parse, an external namesake, a diamond,
  ;; a mutual call, one registration and a definition with no local calls.
  (let* ((graph (workbench-graph-read
                 (json-serialize
                  '(:version 1 :kind "explore" :languages ["elisp"] :skipped 0 :ambiguous 1
                    :scope ["orders.el" "lib/orders.el" "test.el"]
                    :nodes [[0 1 "run" "entry" 8] [0 10 "parse" "definition" 12]
                            [0 14 "parse" "definition" 19] [0 20 "save" "definition" 23]
                            [0 24 "ping" "definition" 27] [0 28 "pong" "definition" 32]
                            [0 36 "isolated" "definition" 39] [0 42 "hook/ready" "hook" 0]
                            [1 1 "parse" "definition" 4] [2 10 "test/run" "test" 12]]
                    :edges [[0 1] [1 3] [2 3] [4 5] [5 4] [7 0] [0 8] [8 0] [9 0] [6 8]]
                    :possible [[0 2 5 "conditional"] [0 8 6 "conditional"]]))))
         (nodes (workbench-graph-nodes graph))
         (verified (workbench-graph-observed graph (list (cons (aref nodes 1) (aref nodes 3))) 'local)))
    (workbench-graph-page (list :graph verified)
                          (workbench-graph-focus verified (aref nodes 0)) 'file nil nil)))

(ert-deftest chiasmus-file/follows-real-identities-and-separates-external-links ()
  (let* ((page (workbench-test-local-file)) (graph (plist-get page :graph))
         (nodes (workbench-graph-nodes graph)))
    (should (workbench-graph-file-map-p page))
    (should (= 8 (length (plist-get page :items))))
    (should (equal (mapcar #'car (plist-get page :right)) (list (aref nodes 1) (aref nodes 2))))
    (should (equal (mapcar #'car (plist-get page :left)) (list (aref nodes 7))))
    (should (equal (plist-get page :outside) '(2 . 1)))
    (should (equal '(static static possible) (mapcar (lambda (r) (nth 3 r)) (workbench-graph-relations page))))
    (let ((totals (plist-get page :local-totals)))
      (should (= 5 (alist-get 'static totals)))
      (should (= 1 (alist-get 'observed totals)))
      (should (= 1 (alist-get 'possible totals))))
    (let ((entry (workbench-graph-page page (plist-get page :focus) 'function nil nil)))
      (should (assq (aref nodes 8) (plist-get entry :right)))
      (should (assq (aref nodes 8) (plist-get entry :left)))
      (should (memq (aref nodes 9) (plist-get (plist-get entry :impact) :tests))))
    (should (memq (aref nodes 8) (mapcar (lambda (c) (plist-get c :item))
                                         (plist-get (workbench-flow-start page) :items))))))

(ert-deftest chiasmus-file/one-box-per-definition-cycles-and-filters-do-not-move-cards ()
  (let* ((page (workbench-test-local-file)) (graph (plist-get page :graph))
         (workbench-graph--views nil) (area '(0 84 1380 540))
         (view (workbench-graph-viewport page area)) (layout (plist-get view :layout))
         (boxes (workbench-graph-layout-boxes layout))
         (nodes (workbench-graph-nodes graph))
         (x (lambda (id) (car (gethash (aref nodes id) boxes)))))
    (should (= 8 (hash-table-count boxes)))
    (should-not (gethash (aref nodes 8) boxes))
    (should (< (funcall x 7) (funcall x 0) (funcall x 1) (funcall x 3)))
    (should (= (funcall x 4) (funcall x 5)))
    (should (gethash (aref nodes 6) boxes))
    (let (used)
      (dolist (item (plist-get page :items))
        (pcase-let ((`(,x ,y ,w ,h) (gethash item boxes)))
          (should (<= 0 x (+ x w) (workbench-graph-layout-width layout)))
          (should (<= 0 y (+ y h) (workbench-graph-layout-height layout)))
          (pcase-dolist (`(,left ,top) used)
            (should (or (>= (abs (- x left)) w) (>= (abs (- y top)) h))))
          (push (list x y) used))))
    (pcase-dolist (`(,filter ,expected) '((nil 7) (possible 1) (observed 1) (static 5)))
      (let* ((projection (workbench-graph-project graph filter))
             (next (workbench-graph-page (list :graph projection) (plist-get page :focus) 'file nil nil))
             (same (workbench-graph-viewport next area)) (count 0))
        (should (eq (plist-get same :layout) layout))
        (workbench-graph-each-edge (append same next)
         (lambda (a b _side kind)
           (should (and a b (or (not filter) (eq kind filter))))
           (cl-incf count)))
        (should (= count expected))
        ;; Canvas uses the bulk fast path for inactive edges.
        (workbench-graph-each-edge (append same next) #'ignore
          (lambda (paths _kind) (should (car paths))))))))

(ert-deftest chiasmus-file/importing-and-clearing-runtime-only-calls-updates-the-endpoints ()
  (let* ((page (workbench-test-local-file)) (base (plist-get page :graph))
         (workbench-graph--views nil) (area '(0 84 1200 480))
         (nodes (workbench-graph-nodes base)) (extra (aref nodes 6))
         (observed (workbench-graph-observed base (list (cons (aref nodes 3) extra)) 'local))
         (cleared (workbench-graph-observed observed nil nil)))
    (cl-loop for graph in (list base observed (workbench-graph-project observed 'static) cleared)
             for role in '(single end end single)
             for count in '(1 2 2 0)
             for next = (workbench-graph-page (list :graph graph) (plist-get page :focus) 'file nil nil)
             for view = (workbench-graph-viewport next area)
             for layout = (plist-get view :layout) do
             (should (eq role (gethash extra (workbench-graph-layout-roles layout))))
             (should (= count (alist-get 'observed (plist-get next :local-totals) 0))))))

(ert-deftest chiasmus-file/no-links-keeps-rows-separate-and-new-files-invalidate-the-layout ()
  (let* ((page (workbench-test-local-file)) (graph (plist-get page :graph))
         (workbench-graph--views nil) (area '(0 84 1250 460))
         (first (workbench-graph-viewport page area))
         (target (aref (workbench-graph-nodes graph) 8))
         (next (workbench-graph-page page (workbench-graph-focus graph target) 'file nil nil))
         (view (workbench-graph-viewport next area)))
    (should (workbench-graph-file-map-p next))
    (should-not (eq (plist-get first :layout) (plist-get view :layout)))
    (should-not (workbench-graph-relations next))
    (should (equal (list target) (workbench-graph-visible-items view)))))

(ert-deftest chiasmus-file/long-chain-and-back-edge-have-bounded-iterative-layout ()
  (let* ((n 1100)
         (graph (workbench-graph-read
                 (json-serialize
                  (list :version 1 :kind "explore" :languages ["python"] :skipped 0 :ambiguous 0
                        :scope ["batch.py"]
                        :nodes (vconcat (cl-loop for i from 1 to n
                                                 collect (vector 0 i (format "step%d" i) "definition" i)))
                        :edges (vconcat (cl-loop for i from 1 below n collect (vector (1- i) i))
                                        [[1099 1097]])))))
         (nodes (workbench-graph-nodes graph))
         (layout (workbench-graph-definition-layout graph (append nodes nil)))
         (boxes (workbench-graph-layout-boxes layout)))
    (should (= (hash-table-count boxes) n))
    (should (< (car (gethash (aref nodes 0) boxes)) (car (gethash (aref nodes 1097) boxes))))
    (should (= (car (gethash (aref nodes 1097) boxes)) (car (gethash (aref nodes 1099) boxes))))))

(ert-deftest chiasmus-file/left-to-right-flow-skips-bypasses-and-never-invents-ends-in-cycles ()
  (let* ((page (workbench-test-local-file)) (graph (plist-get page :graph))
         (workbench-graph--views nil) (area '(0 84 1380 540))
         (nodes (workbench-graph-nodes graph)) (view (workbench-graph-viewport page area))
         (layout (plist-get view :layout)) (roles (workbench-graph-layout-roles layout))
         (chain (workbench-graph-file-chain graph (aref nodes 1) layout)))
    (should (equal (mapcar (lambda (item) (gethash item roles)) (plist-get page :items))
                   '(step step step end loop loop single start)))
    (should (equal "1 start  →  1 end" (workbench-graph-layout-summary layout)))
    (should (workbench-graph-on-chain-p chain (aref nodes 7) (aref nodes 0)))
    (should (workbench-graph-on-chain-p chain (aref nodes 1) (aref nodes 3)))
    (should-not (workbench-graph-on-chain-p chain (aref nodes 0) (aref nodes 3)))
    (dolist (id '(2 4 5 6 8 9)) (should-not (workbench-graph-on-chain-p chain (aref nodes id))))))

(ert-deftest chiasmus-file/endpoint-jumps-respect-direction-identity-and-filters ()
  (let* ((page (workbench-test-local-file)) (graph (plist-get page :graph))
         (nodes (workbench-graph-nodes graph))
         (layout (workbench-graph-definition-layout graph (plist-get page :items))))
    (should (equal (workbench-graph-file-endpoints page layout 'start) (list (aref nodes 7))))
    (should (equal (workbench-graph-file-endpoints page layout 'end) (list (aref nodes 3))))
    (let ((filtered (workbench-graph-page (list :graph (workbench-graph-project graph 'possible))
                                          (plist-get page :focus) 'file nil nil)))
      (should-not (workbench-graph-file-endpoints filtered layout 'start))
      (should-not (workbench-graph-file-endpoints filtered layout 'end)))
    (dolist (id '(4 5 6))
      (let ((other (workbench-graph-page page (workbench-graph-focus graph (aref nodes id)) 'file nil nil)))
        (should-not (workbench-graph-file-endpoints other layout 'start))
        (should-not (workbench-graph-file-endpoints other layout 'end))))))

(ert-deftest chiasmus-file/independent-branches-do-not-cross-when-source-order-reverses ()
  (let* ((graph (workbench-graph-read
                 (json-serialize
                  '(:version 1 :kind "explore" :languages ["python"] :skipped 0 :ambiguous 0
                    :scope ["report.py"]
                    :nodes [[0 1 "north" "entry" 3] [0 4 "south" "entry" 6]
                            [0 7 "save_south" "definition" 9] [0 10 "save_north" "definition" 12]]
                    :edges [[0 3] [1 2]]))))
         (nodes (append (workbench-graph-nodes graph) nil))
         (boxes (workbench-graph-layout-boxes (workbench-graph-definition-layout graph nodes))))
    (should (= (cadr (gethash (nth 0 nodes) boxes)) (cadr (gethash (nth 3 nodes) boxes))))
    (should (= (cadr (gethash (nth 1 nodes) boxes)) (cadr (gethash (nth 2 nodes) boxes))))))

(ert-deftest chiasmus-file/tall-files-fit-readable-columns-and-route-around-intermediate-cards ()
  (let* ((graph (workbench-graph-read
                 (json-serialize
                  (list :version 1 :kind "explore" :languages ["python"] :skipped 0 :ambiguous 0
                        :scope ["batch.py"]
                        :nodes (vconcat (cl-loop for i from 1 to 16
                                                 collect (vector 0 i (format "step%d" i) "definition" i)))
                        :edges (vconcat [[0 1] [0 3]] (cl-loop for i from 2 to 15 collect (vector 1 i)))))))
         (nodes (append (workbench-graph-nodes graph) nil))
         (layout (workbench-graph-definition-layout graph nodes))
         (boxes (workbench-graph-layout-boxes layout))
         (mid (gethash (nth 1 nodes) boxes)))
    (should (> (aref (workbench-graph-camera layout 1500 540 nil) 2) .50))
    (dolist (kind '(possible observed static))
      (let* ((route (workbench-graph-route (gethash (car nodes) boxes) (gethash (nth 3 nodes) boxes) kind))
             (cross (cdr (nth 2 route))))
        (should (< cross (cadr mid)))
        (should (< (- (cadr mid) 30) cross))))
    (should (equal "…logo" (workbench-flow-name '(:name "workbench-map--logo") 6 #'string-width)))))

(ert-deftest chiasmus-file/terminal-shows-both-directions-and-fits-four-stages-in-80-columns ()
  (pcase-dolist (`(,width ,height) '((48 15) (80 22) (116 32)))
    (let ((workbench-graph--views nil) (page (workbench-test-local-file)))
      (with-temp-buffer
        (cl-letf (((symbol-function 'window-body-width) (lambda (&rest _) width))
                  ((symbol-function 'window-body-height) (lambda (&rest _) height)))
          (let ((view (workbench-graph-text-definitions page (selected-window))))
            (should (string-search "From --" (buffer-string)))
            (should (string-search "To --" (buffer-string)))
            (should (string-search "^ start" (buffer-string)))
            (should (string-search "$ end" (buffer-string)))
            (should (< (count-lines (point-min) (point-max)) height))
            (should (seq-every-p (lambda (s) (< (string-width s) width)) (split-string (buffer-string) "\n")))
            (when (= width 80)
              (should (= 8 (length (workbench-graph-visible-items view)))))))))))

(ert-deftest chiasmus-file/shrinking-the-viewport-reveals-a-visible-target-but-respects-deliberate-pan ()
  (let* ((file (workbench-test-local-file)) (big '(0 84 1400 660)) (small '(0 84 450 240))
         (workbench-graph--views nil) (workbench-graph--display (workbench-graph-viewport file big))
         (target (plist-get file :target))
         (box (gethash target (workbench-graph-layout-boxes (plist-get workbench-graph--display :layout)))))
    (workbench-graph-adjust [760 240 1.1] nil)
    (should (workbench-graph--visible-p box (plist-get (workbench-graph-viewport file big) :camera) 1400 660))
    (let ((camera (plist-get (workbench-graph-viewport file small) :camera)))
      (should (= 1.1 (aref camera 2)))
      (should (workbench-graph--visible-p box camera 450 240)))
    (workbench-graph-adjust [1080 330 1.1] nil)
    (should (equal [1080 330 1.1] (plist-get (workbench-graph-viewport file '(0 84 420 215)) :camera)))))

(ert-deftest chiasmus-file/manual-zoom-survives-selecting-neighbours-even-on-a-flow ()
  (let* ((file (workbench-test-local-file)) (area '(0 84 1400 570))
         (workbench-graph--views nil))
    (dolist (page (list file (workbench-flow-start file)))
      (let* ((workbench-graph--display (workbench-graph-viewport page area))
             (next (if (eq page file)
                       (workbench-graph-page page (workbench-graph-focus (plist-get page :graph)
                                                                         (caar (plist-get page :right)))
                                             'file nil nil)
                     (workbench-flow-move page 'right t))))
        (should (<= (aref (plist-get workbench-graph--display :camera) 2) 1.0))
        (workbench-graph-adjust .7 nil)
        (should (< (aref (plist-get (workbench-graph-viewport next area) :camera) 2) .8))))))

(ert-deftest chiasmus-file/long-links-stay-in-the-gutter-on-the-first-row ()
  (pcase-dolist (`(,top ,height) '((28 76) (15 44)))
    (let ((start (list 39 top 226 height)) (end (list 951 top 226 height)) lanes)
      (dolist (kind '(static possible observed))
        (let* ((route (workbench-graph-route start end kind))
               (y (cdr (nth 2 route))))
          ;; Both the topmost stroke and the intermediate card need clearance.
          (should (<= 2 y (- top 5)))
          (should (= y (cdr (nth 3 route))))
          (push y lanes)))
      (should (= 3 (length (delete-dups lanes)))))))

(ert-deftest chiasmus-file/pan-skips-remote-edges-but-keeps-crossing-links ()
  (let* ((graph (workbench-graph-read
                 (json-serialize
                  (list :version 1 :kind "explore" :languages ["python"] :skipped 0 :ambiguous 0
                        :scope ["route.py"]
                        :nodes (vconcat (cl-loop for i from 1 to 30
                                                 collect (vector 0 i (format "step%d" i) "definition" i)))
                        :edges (vconcat (cl-loop for i from 1 below 30 collect (vector (1- i) i))
                                        [[0 29]])))))
         (nodes (workbench-graph-nodes graph))
         (page (workbench-graph-page (list :graph graph) (workbench-graph-focus graph (aref nodes 15))
                                     'file nil nil))
         (workbench-graph--views nil) (area '(0 84 900 460))
         (workbench-graph--display (workbench-graph-viewport page area))
         (boxes (workbench-graph-layout-boxes (plist-get workbench-graph--display :layout)))
         drawn)
    (cl-labels ((paint (a b _side _kind) (push (cons a b) drawn))
                (pair (a b) (cons (gethash (aref nodes a) boxes) (gethash (aref nodes b) boxes))))
      (workbench-graph-each-edge (append workbench-graph--display page) #'paint)
      (should (member (pair 0 29) drawn))
      (should (member (pair 14 15) drawn))
      (should-not (member (pair 0 1) drawn))
      (should-not (member (pair 28 29) drawn))
      (workbench-graph-adjust 'fit nil)
      (setq drawn nil)
      (workbench-graph-each-edge (append (workbench-graph-viewport page area) page) #'paint)
      (should (= 30 (length drawn))))))

(ert-deftest chiasmus-file/hover-labels-the-selection-and-empty-filters-stay-explicit ()
  (workbench-test-load-module "modules/workflows/chiasmus-file-canvas")
  (let* ((file (workbench-test-local-file)) (workbench-graph--views nil)
         (graph (workbench-graph-project (plist-get file :graph) 'observed))
         (page (workbench-graph-page (list :graph graph) (plist-get file :focus) 'file nil nil))
         (peer (caar (plist-get file :right)))
         (hover (append (list :hover (list :card peer nil) :preview peer)
                        (workbench-graph-viewport page '(0 84 1380 540)) page))
         (workbench-map--hits nil)
         (workbench-map--brush
          (workbench-canvas-make-brush :surface (workbench-canvas-make-surface 980 230)
                                       :scale 1 :colours (workbench-map--palette)))
         labels)
    (cl-letf (((symbol-function 'workbench-map--width) (lambda (_font s) (* 8 (string-width s))))
              ((symbol-function 'workbench-map--label) (lambda (_x _y s &rest _) (push s labels))))
      (workbench-file-map--detail hover 0 0)
      (workbench-map--preview hover 0 0 980 230))
    (should (member "parse" labels))
    (should (member "Preview" labels))
    (should (seq-some (lambda (label) (string-match-p "Selected +run +L1" label)) labels))
    (should (member "None in this view" labels))
    (with-temp-buffer
      (workbench-graph-text-definitions page (selected-window))
      (should (string-search "No observed links here" (buffer-string))))))

(provide 'test-chiasmus-file)
;;; test-chiasmus-file.el ends here
