;;; workflows/command-centre-svg.el -*- lexical-binding: t; -*-

;; SVG renderer for the IC (individual contributor) command centre view.

(require 'svg)
(require 'subr-x)

(defvar workbench-cc--buffer-name)
(defvar workbench-jira-wip-limit)

(declare-function workbench-view-buffer "../tools/display")
(declare-function workbench-view-save-selections "../tools/display")
(declare-function workbench-view-restore-selections "../tools/display")
(declare-function workbench-cc--comment-status "command-centre-text")
(declare-function workbench-cc--repo-sync "command-centre-text")
(declare-function workbench-cc--service-label "command-centre-text")
(declare-function workbench-cc--queue-label "command-centre-text")
(declare-function workbench-cc--greeting "command-centre")
(declare-function workbench-jira-error-p "../tools/jira")
(declare-function workbench-jira-error-reason "../tools/jira")

;;; ── Theme Helpers ──────────────────────────────────────────────────────────

(defun workbench-cc--theme-colour (face attr)
  "Get colour from FACE's ATTR, falling back to defaults."
  (or (face-attribute face attr nil t) "#ffffff"))

(defun workbench-cc--colours ()
  "Get theme-aware colour palette."
  (list :bg (workbench-cc--theme-colour 'default :background)
        :fg (workbench-cc--theme-colour 'default :foreground)
        :dim (workbench-cc--theme-colour 'shadow :foreground)
        :accent (workbench-cc--theme-colour 'font-lock-keyword-face :foreground)
        :green (workbench-cc--theme-colour 'success :foreground)
        :yellow (workbench-cc--theme-colour 'warning :foreground)
        :red (workbench-cc--theme-colour 'error :foreground)))

(defun workbench-cc--darken (colour amount)
  "Darken COLOUR hex string by AMOUNT (0-1)."
  (if (and colour (string-prefix-p "#" colour))
      (let* ((r (string-to-number (substring colour 1 3) 16))
             (g (string-to-number (substring colour 3 5) 16))
             (b (string-to-number (substring colour 5 7) 16)))
        (format "#%02x%02x%02x"
                (round (* r (- 1 amount)))
                (round (* g (- 1 amount)))
                (round (* b (- 1 amount)))))
    (or colour "#333333")))

(defun workbench-cc--lighten (colour amount)
  "Lighten COLOUR hex string by AMOUNT (0-1)."
  (if (and colour (string-prefix-p "#" colour))
      (let* ((r (string-to-number (substring colour 1 3) 16))
             (g (string-to-number (substring colour 3 5) 16))
             (b (string-to-number (substring colour 5 7) 16)))
        (format "#%02x%02x%02x"
                (min 255 (round (+ r (* (- 255 r) amount))))
                (min 255 (round (+ g (* (- 255 g) amount))))
                (min 255 (round (+ b (* (- 255 b) amount))))))
    (or colour "#444444")))

;;; ── SVG Drawing ────────────────────────────────────────────────────────────

(defun workbench-cc--arc (svg cx cy r width start-deg end-deg colour)
  "Draw an arc on SVG from START-DEG to END-DEG."
  (let* ((start-rad (* (/ start-deg 180.0) float-pi))
         (end-rad (* (/ end-deg 180.0) float-pi))
         (x1 (+ cx (* r (cos start-rad))))
         (y1 (+ cy (* r (sin start-rad))))
         (x2 (+ cx (* r (cos end-rad))))
         (y2 (+ cy (* r (sin end-rad))))
         (large-arc (if (> (- end-deg start-deg) 180) 1 0))
         (d (format "M %f %f A %d %d 0 %d 1 %f %f"
                    x1 y1 r r large-arc x2 y2)))
    (dom-append-child svg
      (dom-node 'path `((d . ,d)
                        (fill . "none")
                        (stroke . ,colour)
                        (stroke-width . ,(number-to-string width))
                        (stroke-linecap . "round"))))))

;;; ── Layout in logical pixels ───────────────────────────────────────────────

(defun workbench-cc--svg-label (svg text x y width colour &optional size bold)
  "Draw one label within WIDTH pixels.  Reserve space for monospace glyphs."
  (let* ((font-size (or size 14))
         (columns (max 1 (floor width (* 0.65 font-size)))))
    (svg-text svg (truncate-string-to-width (or text "") columns nil nil "…")
              :x x :y y :font-size font-size :font-family "monospace"
              :font-weight (if bold "bold" "normal") :fill colour)))

(defun workbench-cc--svg-section (svg x y width colours)
  "Separate sections after Y and return the next heading baseline."
  (svg-line svg x (+ y 20) (+ x width) (+ y 20)
            :stroke (workbench-cc--darken (plist-get colours :dim) 0.5) :stroke-width 1)
  (+ y 50))

(defun workbench-cc--svg-gauge (svg x y tickets colours)
  "Draw the WIP gauge for TICKETS at X, Y.  A failed query has no count."
  (let* ((count (unless (workbench-jira-error-p tickets) (length tickets)))
         (limit workbench-jira-wip-limit)
         (colour (cond ((null count) :dim)
                       ((>= count limit) :red)
                       ((>= count (- limit 2)) :yellow)
                       (t :green)))
         (cx (+ x 48))
         (cy (+ y 38)))
    (svg-circle svg cx cy 41 :fill "none" :stroke-width 9
                :stroke (workbench-cc--darken (plist-get colours :dim) 0.6))
    (when (and count (> count 0))
      (workbench-cc--arc svg cx cy 41 9 -90
                         (- (min 359.9 (/ (* 360.0 count) (max 1 limit))) 90)
                         (plist-get colours colour)))
    (svg-text svg (format "%s/%d" (or count "?") limit)
              :x cx :y (+ cy 4) :font-size 20 :font-weight "bold"
              :fill (plist-get colours :fg) :font-family "monospace" :text-anchor "middle")
    (svg-text svg "WIP" :x cx :y (+ cy 22) :font-size 11
              :fill (plist-get colours :dim) :font-family "monospace" :text-anchor "middle")))

(defun workbench-cc--svg-ticket (svg ticket x y width colours)
  "Draw TICKET and return the baseline of the next active ticket."
  (let* ((activity (workbench-cc--comment-status ticket))
         (style (cdr activity))
         (colour (plist-get colours (pcase style ('success :green) ('warning :yellow) (_ :dim))))
         (type (plist-get ticket :type))
         (parent (plist-get ticket :parent))
         (comment (plist-get ticket :comment))
         (details (string-join (delq nil (list (and parent (concat "↑ " parent)) comment)) "   ·   "))
         (status-width 157))
    (svg-rectangle svg x (- y 12) 3 (if (string-empty-p details) 16 34) :fill colour)
    (workbench-cc--svg-label svg (pcase type ("Bug" "●") ("Feature" "◆") (_ "■"))
                             (+ x 9) y 20
                             (plist-get colours (pcase type ("Bug" :red) ("Feature" :accent) (_ :fg))) 12)
    (workbench-cc--svg-label svg (concat (plist-get ticket :key) "  " (plist-get ticket :summary))
                             (+ x 26) y (- width status-width 36)
                             (plist-get colours (if (eq style 'warning) :yellow :fg)))
    (workbench-cc--svg-label svg (car activity) (- (+ x width) status-width) y status-width colour 12)
    (if (string-empty-p details)
        (+ y 28)
      (workbench-cc--svg-label svg details (+ x 26) (+ y 18) (- width 26) (plist-get colours :dim) 12)
      (+ y 46))))

(defun workbench-cc--svg-queue (svg queue tickets x y width colours)
  "Render QUEUE with TICKETS inside WIDTH and return the bottom edge."
  (let ((failed (workbench-jira-error-p tickets)))
    (workbench-cc--svg-label svg (workbench-cc--queue-label queue)
                             x y width (plist-get colours :accent) 15 t)
    (setq y (+ y 26))
    (cond
     ((or failed (null tickets))
      (workbench-cc--svg-label
       svg (if failed (concat "⚠ " (workbench-jira-error-reason tickets))
             (pcase queue (:wip "No active tickets") (:done "Nothing recent") (_ "Queue empty")))
       x y width (plist-get colours (if failed :red :dim)))
      (+ y 6))
     ((eq queue :wip)
      (dolist (ticket tickets)
        (setq y (workbench-cc--svg-ticket svg ticket x y width colours)))
      (- y 18))
     (t
      (dolist (ticket tickets)
        (workbench-cc--svg-label svg (concat (plist-get ticket :key) "  " (plist-get ticket :summary))
                                 x y width (plist-get colours (if (eq queue :done) :green :fg)))
        (setq y (+ y 24)))
      (- y 18)))))

(defun workbench-cc--svg-repositories (svg repos x y width colours)
  "Draw REPOS, sharing space left by fixed metadata between name and branch."
  (let* ((time-width (min 190 (max 128 (/ width 6))))
         (sync-width (min 116 (max 73 (/ width 11))))
         (state-width (min 145 (max 96 (/ width 8))))
         (text-width (/ (- width state-width sync-width time-width) 2))
         (branch-x (+ x text-width))
         (state-x (+ branch-x text-width))
         (sync-x (+ state-x state-width))
         (time-x (+ sync-x sync-width))
         (dim (plist-get colours :dim)))
    (workbench-cc--svg-label svg "REPOSITORIES" x y width (plist-get colours :accent) 15 t)
    (if (null repos)
        (progn
          (workbench-cc--svg-label svg "No recent repositories" x (+ y 26) width dim)
          (+ y 32))
      (workbench-cc--svg-label svg "BRANCH" branch-x y text-width dim 12 t)
      (workbench-cc--svg-label svg "STATUS" state-x y state-width dim 12 t)
      (workbench-cc--svg-label svg "SYNC" sync-x y sync-width dim 12 t)
      (workbench-cc--svg-label svg "LAST COMMIT" time-x y time-width dim 12 t)
      (setq y (+ y 26))
      (dolist (repo repos)
        (let* ((dirty (plist-get repo :dirty))
               (unknown (eq (plist-get repo :state) 'unknown))
               (clean (and (not unknown) (zerop dirty)))
               (colour (plist-get colours (if clean :green :yellow)))
               (last-msg (plist-get repo :last-msg)))
          (svg-rectangle svg x (- y 12) 3 (if (string-empty-p (or last-msg "")) 16 34)
                         :fill colour)
          (workbench-cc--svg-label svg (plist-get repo :name) (+ x 12) y (- text-width 24)
                                   (plist-get colours :fg) 14 t)
          (workbench-cc--svg-label svg (plist-get repo :branch) branch-x y (- text-width 12) dim)
          (workbench-cc--svg-label svg (cond (unknown "unknown") (clean "clean")
                                              (t (format "%d changed" dirty)))
                                   state-x y (- state-width 6) colour 12)
          (workbench-cc--svg-label svg (workbench-cc--repo-sync repo)
                                   sync-x y (- sync-width 6) dim 12)
          (workbench-cc--svg-label svg (plist-get repo :last-commit) time-x y time-width dim 12)
          (if (string-empty-p (or last-msg ""))
              (setq y (+ y 28))
            (workbench-cc--svg-label svg last-msg (+ x 12) (+ y 18) (- width 12) dim 12)
            (setq y (+ y 46)))))
      (- y 18))))

(defun workbench-cc--svg-standup (svg commits x y width colours)
  "Draw COMMITS with bounded time, repository and message columns."
  (let* ((time-width 140)
         (repo-width (min 352 (round (* 0.29 width))))
         (repo-x (+ x time-width))
         (message-x (+ repo-x repo-width)))
    (workbench-cc--svg-label svg "STANDUP" x y width (plist-get colours :accent) 15 t)
    (setq y (+ y 26))
    (if (null commits)
        (progn
          (workbench-cc--svg-label svg "No recent commits" x y width (plist-get colours :dim))
          (+ y 6))
      (dolist (commit commits)
        (workbench-cc--svg-label svg (plist-get commit :time) x y (- time-width 10)
                                 (plist-get colours :dim) 12)
        (workbench-cc--svg-label svg (plist-get commit :repo) repo-x y (- repo-width 10)
                                 (plist-get colours :accent) 12)
        (workbench-cc--svg-label svg (plist-get commit :msg) message-x y
                                 (- width time-width repo-width) (plist-get colours :fg))
        (setq y (+ y 24)))
      (- y 18))))

(defun workbench-cc--svg-infrastructure (svg infra x y width colours)
  "Draw service states from INFRA and wrap container names into two columns."
  (let ((containers (plist-get infra :containers))
        (column (/ width 3))
        (position x))
    (workbench-cc--svg-label svg "INFRASTRUCTURE" x y width (plist-get colours :accent) 15 t)
    (setq y (+ y 26))
    (dolist (service '(("Colima" . :colima) ("Spark" . :spark) ("Docker" . :docker)))
      (let* ((state (plist-get infra (cdr service)))
             (label (concat (car service) " " (workbench-cc--service-label state)
                            (when (and (eq (cdr service) :docker) containers)
                              (format " (%d)" (length containers))))))
        (svg-circle svg (+ position 5) (- y 5) 5
                    :fill (plist-get colours (pcase state ('unavailable :dim) ('nil :red) (_ :green))))
        (workbench-cc--svg-label svg label (+ position 16) y (- column 20) (plist-get colours :fg)))
      (setq position (+ position column)))
    (when containers
      (let ((first (+ x 124))
            (span (/ (- width 124) 2)))
        (workbench-cc--svg-label svg "Containers" x (+ y 24) 120 (plist-get colours :dim) 12 t)
        (while containers
          (setq y (+ y 24))
          (workbench-cc--svg-label svg (pop containers) first y (- span 16) (plist-get colours :dim) 12)
          (when containers
            (workbench-cc--svg-label svg (pop containers) (+ first span) y span
                                     (plist-get colours :dim) 12)))))
    (+ y 6)))

(defun workbench-cc--svg-document (data width height scale)
  "Lay out DATA in a logical WIDTH and HEIGHT, rasterised at SCALE."
  (let* ((svg (svg-create (round (* width scale)) (round (* height scale))))
         (colours (workbench-cc--colours))
         (bg (plist-get colours :bg))
         (inner (min 1260 (- width 64)))
         (x (/ (- width inner) 2))
         (half (/ (- inner 40) 2))
         (y 84)
         (tickets (plist-get data :tickets)))
    (svg-rectangle svg 0 0 width "100%" :fill bg)
    (svg-rectangle svg 0 0 width 50 :fill (workbench-cc--lighten bg 0.05))
    (workbench-cc--svg-label svg (workbench-cc--greeting) x 32 (- inner 284)
                             (plist-get colours :fg) 21 t)
    (workbench-cc--svg-label svg (plist-get data :time) (- (+ x inner) 270) 32 270
                             (plist-get colours :dim))

    (workbench-cc--svg-gauge svg x y tickets colours)
    (setq y (max (+ y 90) (workbench-cc--svg-queue
                           svg :wip tickets (+ x 120) y (- inner 120) colours)))
    (setq y (workbench-cc--svg-section svg x y inner colours))
    (setq y (max (workbench-cc--svg-queue svg :next (plist-get data :next) x y half colours)
                 (workbench-cc--svg-queue svg :done (plist-get data :done)
                                           (+ x half 40) y half colours)))
    (dolist (section '((:repos . workbench-cc--svg-repositories)
                       (:commits . workbench-cc--svg-standup)
                       (:infra . workbench-cc--svg-infrastructure)))
      (setq y (workbench-cc--svg-section svg x y inner colours))
      (setq y (funcall (cdr section) svg (plist-get data (car section)) x y inner colours)))
    (setq y (workbench-cc--svg-section svg x y inner colours))
    (workbench-cc--svg-label svg "[RET] open ticket    [r] redraw    [R] refresh    [q] quit"
                             x y inner (plist-get colours :accent) 13)

    ;; The viewBox scales every section, including stroke widths, uniformly.
    (setq height (max height (+ y 30)))
    (dom-set-attribute svg 'viewBox (format "0 0 %d %d" width height))
    (dom-set-attribute svg 'height (round (* height scale)))
    svg))

(defun workbench-cc--render-svg (data width height scale &optional zoom)
  "Fit DATA into WIDTH and HEIGHT at backing SCALE and logical type ZOOM."
  (let* ((buf (workbench-view-buffer workbench-cc--buffer-name 'workbench-cc-mode))
         (unit (/ (or zoom 100) 100.0))
         (svg (workbench-cc--svg-document data (floor width unit) (floor height unit)
                                         (* scale unit)))
         (extent (/ (dom-attr svg 'height) (float scale)))
         (tall (> extent height)))
    (with-current-buffer buf
      (let ((inhibit-read-only t)
            (rows (when (get-text-property (point-min) 'display)
                    (workbench-view-save-selections #'line-number-at-pos)))
            (image (svg-image svg :scale (/ 1.0 scale))))
        (erase-buffer)
        (setq-local truncate-lines t line-prefix nil wrap-prefix nil)
        (if tall
            (insert-sliced-image image nil nil (ceiling extent (* 22 unit)) 1)
          (insert-image image))
        (workbench-view-restore-selections
         rows (lambda (row)
                (goto-char (point-min))
                (when (and row tall)
                  (forward-line (1- row))
                  (when (eobp) (forward-line -1)))))))
    buf))

(provide 'workbench-command-centre-svg)
;;; workflows/command-centre-svg.el ends here
