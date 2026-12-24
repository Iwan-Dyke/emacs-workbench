;;; workflows/slides-art.el --- Illustrations for the slide stage -*- lexical-binding: t; -*-

;; Artwork uses a 1280 by 720 grid. Every element is redrawn at the
;; current backing size. Deck metadata can select art but never run it.
(require 'cl-lib)
(declare-function workbench-canvas-path "../tools/canvas-path")
(declare-function workbench-canvas-disc "../tools/canvas-path")
(declare-function workbench-canvas-gradient "../tools/canvas-path")
(declare-function workbench-canvas-box "../tools/canvas-ui")
(declare-function workbench-canvas-segment "../tools/canvas-path")

(defun workbench-slides--sky (b dawn)
  "Paint the sky, moon and distant ridges on brush B, optionally at DAWN."
  (let ((high (if dawn #xff1e435e #xff162b51))
        (middle (if dawn #xffcc7c73 #xff33588b))
        (low (if dawn #xffffc088 #xffeb9480)))
    (workbench-canvas-gradient b 640 0 640 250 high middle)
    (workbench-canvas-gradient b 640 250 640 178 middle low)
    (workbench-canvas-box b 640 428 640 292 low)
    (unless dawn
      (dolist (p '((810 98 1.7) (894 52 1.2) (925 137 1.2) (1152 67 1.8) (1214 158 1.2)
                   (987 78 1.5) (1087 120 1) (767 212 1.5) (838 180 1) (1181 221 1.5)
                   (807 277 1.5) (1155 123 1) (1251 74 1.5) (867 235 1.4) (1092 45 1.2)))
        (workbench-canvas-disc b (car p) (cadr p) (nth 2 p) #xfffff0cf))
      (workbench-canvas-path b #xffffe0a3 [[858 133] [860 143] [869 145] [860 147]
                                           [858 157] [856 147] [847 145] [856 143]]))
    (workbench-canvas-disc b 1014 (if dawn 330 261) 126 (if dawn #xffffdd99 #xffffd29f))
    ;; Long ribbons of cloud cross the disc.
    (workbench-canvas-path b (if dawn #xffffb278 #xffefb09e)
                           [[1033 245] [1280 225] [1280 245]]
                           [[749 289] [989 281] [901 291]])
    (workbench-canvas-path b (if dawn #xffb96259 #xff615785)
                           [[640 320] [816 379 926 339] [1030 301 1085 319]
                            [1198 351 1280 267] [1280 483] [640 483]])
    (workbench-canvas-path b (if dawn #xff874657 #xff383f67)
                           [[640 318] [719 285 857 352] [986 411 1148 342]
                            [1225 312 1280 327] [1280 530] [640 530]])))

(defun workbench-slides--city (b)
  "Light a small skyline in the distance on B."
  (dolist (tower '((733 340 33) (772 316 16) (792 286 24) (818 321 43)
                   (890 354 27) (921 337 34) (958 363 19) (983 320 36)
                   (1060 339 37) (1101 297 24) (1129 274 37) (1166 316 24)
                   (1195 327 35) (1231 239 28) (1259 293 23)))
    (pcase-let ((`(,x ,y ,w) tower))
      (workbench-canvas-box b x y w (- 438 y) #xff253255)
      (workbench-canvas-box b x y 4 (- 438 y) #xff3a496d)
      (dotimes (i (floor (- 408 y) 11))
        (dotimes (j (/ (- w 4) 7))
          (when (memq (mod (+ x (* 3 i) (* j j) (* i j)) 7) '(0 1))
            (workbench-canvas-box b (+ x 6 (* 7 j)) (+ y 7 (* i 11)) 3 4
                                  (if (cl-evenp i) #xffffc894 #xff718eae)))))))
  (dolist (p '((803 286) (1148 274) (1245 239)))
    (workbench-canvas-box b (car p) (- (cadr p) 32) 2 33 #xff243456)
    (workbench-canvas-disc b (1+ (car p)) (- (cadr p) 32) 2 :accent)))

(defun workbench-slides--viaduct (b)
  "Draw receding hills, the viaduct and arch shadows on B."
  (workbench-canvas-path b #xff152744 [[640 417] [846 351 1014 403] [1210 358 1280 380]
                                       [1280 720] [640 720]])
  (workbench-canvas-path b #xff25536a [[640 527] [824 593 984 547] [1162 497 1280 533]
                                       [1280 720] [640 720]])
  (workbench-canvas-path b #xff1b3a56 [[640 540] [932 683 1280 558] [1280 720] [640 720]])
  (cl-loop for x from 670 to 1280 by 132 do
           (workbench-canvas-path b #xff0b182d
             (vector (vector x 470) (vector (+ x 133) 470)
                     (vector (+ x 133) 685) (vector (+ x 110) 685)
                     (vector (+ x 110) 550) (vector (+ x 110) 497 (+ x 57) 497)
                     (vector (+ x 4) 497 (+ x 4) 550) (vector (+ x 4) 685)
                     (vector x 685)))
           (workbench-canvas-path b #xff30506b
             (vector (vector (+ x 62) 497) (vector (+ x 103) 501 (+ x 102) 554)
                     (vector (+ x 102) 685) (vector (+ x 110) 685)
                     (vector (+ x 110) 550) (vector (+ x 110) 497 (+ x 62) 497))))
  (workbench-canvas-box b 665 467 615 14 #xff0b182d)
  (workbench-canvas-box b 665 467 615 3 #xff668ba1)
  (workbench-canvas-box b 665 481 615 3 #xff254b67))

(defun workbench-slides--train (b)
  "Draw the leading car and trailing carriages on B."
  (workbench-canvas-path b #xffffebc4
                         [[1280 401] [908 401] [889 401 869 417] [830 447]
                          [820 454 836 456] [1280 456]])
  (workbench-canvas-path b #xff13263e
                         [[897 409] [912 409] [884 429] [858 431]
                          [877 414] [886 409 897 409]])
  (workbench-canvas-path b #xffef644a
                         [[1280 435] [895 435] [876 435 845 449] [866 446 904 446] [1280 446]])
  (workbench-canvas-path b #xff36898f
                         [[1280 449] [886 449] [836 453] [871 459] [1280 459]])
  (workbench-canvas-box b 888 459 392 5 #xff0a192a)
  (cl-loop for x from 941 to 1280 by 148 do
           (workbench-canvas-box b (- x 18) 410 13 38 #xff29616d)
           (workbench-canvas-box b (- x 16) 413 8 13 #xff102844)
           (dotimes (i 5)
             (let ((left (+ x (* i 25))))
               (workbench-canvas-box b left 413 21 15 #xff0c2641)
               (workbench-canvas-box b (1+ left) 414 19 10
                                     (if (memq i '(1 3)) #xffffb05d #xffffd992))
               (workbench-canvas-box b (+ left 11) 414 1 14 #xff654d4d)))
           (workbench-canvas-box b (+ x 124) 401 5 58 #xff182d42)
           (workbench-canvas-path b #xffc0bda9
             (vector (vector x 401) (vector (+ x 7) 395) (vector (+ x 65) 395)
                     (vector (+ x 70) 401))))
  (workbench-canvas-path b #xffc58967 [[837 445] [725 449] [725 453]])
  (workbench-canvas-disc b 840 445 4 #xfffff4ba))

(defun workbench-slides--water (b dawn)
  "Paint a lake with a reflection on B at twilight or DAWN."
  (workbench-canvas-gradient b 640 417 640 303
                             (if dawn #xfff0ac79 #xff638eb0) #xff0e2844)
  (dolist (r '((902 418 212) (936 423 163) (949 427 124) (926 432 168)
               (908 438 89) (1014 438 57) (920 443 119) (987 449 92)
               (927 455 128) (963 462 59) (980 468 66) (1020 476 37)
               (990 484 36) (964 494 28) (970 506 44) (996 517 12)))
    (workbench-canvas-box b (car r) (cadr r) (nth 2 r) 2 #xffffdba1))
  (workbench-canvas-path b #xff193754
    [[640 317] [747 343 798 403] [901 443] [640 443]]
    [[1280 354] [1196 389 1168 417] [1092 430] [1280 430]])
  (workbench-canvas-path b #xff10263f
    [[640 390] [717 400 811 484] [949 550 1280 471] [1280 720] [640 720]])
  (dolist (p '((768 388 98) (799 357 145) (825 412 100)
               (1219 416 103) (1185 449 83) (1266 371 139)))
    (pcase-let ((`(,x ,y ,h) p))
      (dolist (i '(0 1 2))
        (let ((top (+ y (* i 0.21 h)))
              (w (* h (+ 0.10 (* i 0.04)))))
          (workbench-canvas-path b #xff10263f
            (vector (vector x top) (vector (- x w) (+ top (* h 0.6)))
                    (vector (+ x w) (+ top (* h 0.6))))))))))

(defun workbench-slides--slab (b x y r h top left right)
  "Draw an isometric block around X,Y with radius R and height H on B."
  (let* ((d (/ r 2.0)) (a (vector (- x r) y)) (c (vector (+ x r) y))
         (front (vector x (+ y d))) (foot (vector x (+ y d h))))
    (workbench-canvas-path b left (vector a front foot (vector (- x r) (+ y h))))
    (workbench-canvas-path b right (vector front c (vector (+ x r) (+ y h)) foot))
    (workbench-canvas-path b top (vector a (vector x (- y d)) c front))))

(defun workbench-slides--layers (b)
  "Illustrate a data pipeline as three floating layers on brush B."
  (workbench-canvas-disc b 968 352 274 #xff112b43)
  (dolist (p '((721 190 4) (791 108 2) (820 562 2) (1122 94 3)
               (1168 580 3) (1232 216 2) (718 521 3) (1152 133 2)))
    (workbench-canvas-disc b (car p) (cadr p) (nth 2 p) #xff508698))
  (cl-loop for y in '(466 372 278)
           for top in '(#xff194562 #xff207e8a #xff7ce1d2)
           for side in '(#xff12324e #xff155369 #xff278287)
           for edge in '(#xff235d73 #xff208791 #xff38afa9)
           do (workbench-slides--slab b 968 y 220 26 top side edge)
           ;; Perspective grid on the upper surface.
           (dotimes (i 6)
             (let ((u (* 44 i)) (ink (if (= y 278) #xffb8f8de #xff53b6b4)))
               (workbench-canvas-segment b (+ 748 u) (+ y (/ u 2)) (+ 968 u)
                                         (+ y (/ u 2) -110) 1.5 ink)
               (workbench-canvas-segment b (+ 748 u) (- y (/ u 2)) (+ 968 u)
                                         (+ y 110 (- (/ u 2))) 1.5 ink)))
           (dotimes (i 3)
             (workbench-canvas-disc b (+ 766 (* i 13)) (+ y 21 (* i 6.5)) 3.2
                                    (if (= i 0) :accent :fg))))
  (dolist (x '(748 968 1188))
    (dotimes (i 2)
      (let ((y (+ (if (= x 968) 421 311) (* i 94))))
        (dotimes (j 5)
          (workbench-canvas-box b (1- x) (+ y (* 12 j)) 2 6 :blue)))))
  (cl-loop for x in '(884 948 1012 1076) for h in '(46 72 104 144)
           for y = (- 278 (/ (- x 968) 2) h)
           do (workbench-slides--slab b x y 24 h #xffffe4aa #xffff8158 #xffe95343))
  (workbench-canvas-path b :fg [[828 138] [831 152] [845 155] [831 158]
                                [828 172] [825 158] [811 155] [825 152]]))

(defun workbench-slides--art (brush motif dawn)
  "Render MOTIF in the right half of BRUSH.  Use DAWN for the final slide."
  (pcase motif
    ("none" nil)
    ("layers" (workbench-slides--layers brush))
    (_
    (workbench-slides--sky brush dawn)
    (if (equal motif "rail")
        (progn (workbench-slides--city brush)
               (workbench-slides--viaduct brush)
               (workbench-slides--train brush))
      (workbench-slides--water brush dawn))
    ;; Crop to an arched window. The footer remains on solid ground.
    (workbench-canvas-path brush :bg
      [[630 0] [1040 0] [695 35 695 342] [695 630 1015 630]
       [1180 630 1280 537] [1280 720] [630 720]]))))

(provide 'workbench-slides-art)
;;; slides-art.el ends here
