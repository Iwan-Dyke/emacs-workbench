;;; knot-types.el --- Shared layouts for KNOT records -*- lexical-binding: t; -*-

;; Consumers need these definitions while compiling generalized setters.
;; Do not start workers or load the workspace from this file.
(require 'cl-lib)
(declare-function workbench-knot--scene "knot-live")

;; One data owner per daemon. Frames own their actual windows and pixel buffers.
(cl-defstruct (workbench-knot--session (:conc-name workbench-knot--))
  config model folders signature last stale reader writer debounce poll watches watch-ids
  (generation 0) pending simulation wheel paused stages (name "KNOT") views
  (desks (make-hash-table :test 'eq))
  (positions (make-hash-table :test 'equal))
  (library t) inspector selected edge anchor overview filter layer back forward
  (depth 1) (zoom 1.0) (x 0) (y 0) (width 800) (height 600))

;; A frame's navigation, search and question history.
(cl-defstruct (workbench-knot--desk (:conc-name workbench-knot--desk-))
  tab graph-seen (sidebar t) (facet 'all) (search "") (sort 'title) (page 0)
  expanded results visits reading full trail
  (query "{\"ask\":\"claims\"}") builder picker (needle "") (offset 0)
  job answer problem stamp cache cache-stamp disclosures)

;; The solver and the mouse handler share a single rendered scene.
(cl-defstruct (workbench-knot--scene (:conc-name workbench-knot--scene-))
  points edges bounds image surface bg markers paths screen ids small)

(defconst workbench-knot--presets
  '(("claims" . "Query builder") ("dependencies" . "Dependencies")
    ("decisions" . "Decision paths") ("shared" . "Shared passages")
    ("earlier" . "Earlier revisions") ("about" . "About a subject") ("citing" . "Citing a note")))

(provide 'workbench-knot-types)
;;; knot-types.el ends here
