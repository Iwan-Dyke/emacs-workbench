;;; knot-test-helper.el --- Local KNOT modules and three-node fixture -*- lexical-binding: t; -*-

(require 'test-helper)
(workbench-test-load-module "modules/workflows/repos-cache")
(dolist (file '("tools/canvas-draw" "workflows/knot" "workflows/knot-data"
                "workflows/knot-graph" "workflows/knot-reader" "workflows/knot-ui"
                "workflows/knot-workspace"))
  (workbench-test-load-module (concat "modules/" file)))

(defun workbench-test-knot ()
  (let* ((model (json-parse-string
                 "{\"order\":[\"a\",\"b\",\"c\"],
                   \"nodes\":{\"a\":{\"title\":\"A\",\"edges\":[\"ab\"]},
                              \"b\":{\"title\":\"B\",\"edges\":[\"ab\",\"bc\"]},
                              \"c\":{\"title\":\"C\",\"edges\":[\"bc\"]}},
                   \"edges\":{\"ab\":{\"from\":\"a\",\"to\":\"b\"},
                              \"bc\":{\"from\":\"b\",\"to\":\"c\"}},
                   \"sources\":{},\"bodies\":{}}" :array-type 'list))
         (s (make-workbench-knot--session :config (list workbench/profile)
                                          :model model :selected "a" :anchor "a")))
    (maphash (lambda (_ row) (puthash "type" "entity" row)) (gethash "nodes" model))
    (maphash (lambda (_ row) (puthash "label" "links" row)) (gethash "edges" model))
    (workbench-knot--index s)
    s))

(provide 'knot-test-helper)

;;; knot-test-helper.el ends here
