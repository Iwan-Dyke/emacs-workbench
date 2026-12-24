;;; test-canvas-ui.el --- Shared Canvas image lifecycle -*- lexical-binding: t; -*-

(require 'test-helper)
(workbench-test-load-module "modules/tools/canvas-ui")

(ert-deftest canvas-ui/reuse-only-the-same-logical-and-backing-size ()
  (cl-letf (((symbol-function 'create-image)
             (lambda (data type _p &rest props)
               (append (list 'image :type type :data data) props))))
    (let* ((image (workbench-canvas-image nil 30 20 2))
           (other (workbench-canvas-image nil 30 20 2))
           (surface (workbench-canvas-image-surface image #xff223344)))
      (should (eq image (workbench-canvas-image image 30 20 2)))
      (should (= 60 (workbench-canvas-surface-width surface)))
      (should (= 40 (workbench-canvas-surface-height surface)))
      (should (eq (workbench-canvas-surface-vec surface) (plist-get (cdr image) :data)))
      (should (= #xff223344 (aref (plist-get (cdr image) :data) 2399)))
      (should (= 0 (aref (plist-get (cdr other) :data) 2399)))
      (should-not (eq (plist-get (cdr image) :id) (plist-get (cdr other) :id)))
      (should-not (eq image (workbench-canvas-image image 60 40 1)))
      (should-not (eq image (workbench-canvas-image image 30 20 1)))
      (should-not (eq image (workbench-canvas-image image 30 22 2))))))

(ert-deftest canvas-ui/display-refreshes-the-original-spec-once-and-preserves-text ()
  (with-temp-buffer
    (let ((image (list 'image :type 'canvas :data [0])) refreshed)
      (cl-letf (((symbol-function 'canvas-refresh)
                 (lambda (spec immediate) (when immediate (push spec refreshed)))))
        (workbench-canvas-insert image "First\nSecond" 'pointer 'crosshair)
        (insert "Native")
        (should (equal (buffer-string) "First\nSecondNative"))
        (should (eq image (get-text-property 1 'display)))
        (should (eq image (get-text-property 8 'display)))
        (should (eq 'crosshair (get-text-property 8 'pointer)))
        (should-not (get-text-property 13 'display))
        (should (and (eq (car refreshed) image) (null (cdr refreshed))))))))

(ert-deftest canvas-ui/watch-only-redraws-live-changed-views ()
  (save-window-excursion
    (with-temp-buffer
      (switch-to-buffer (current-buffer))
      (let (changed painted)
        (workbench-canvas-watch (lambda () (setq painted t)) (lambda (_) changed))
        (workbench-canvas--resize)
        (should-not workbench-view--resize-timer)
        (setq changed t)
        (workbench-canvas--resize)
        (should (timerp workbench-view--resize-timer))
        (should-not painted)
        (workbench-view--cancel-resize)))))

(provide 'test-canvas-ui)
;;; test-canvas-ui.el ends here
