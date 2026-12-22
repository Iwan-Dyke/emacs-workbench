# 0075. Separate Jira zoom from display density

Date 2026-12-22 · Accepted · Supersedes the Retina scaling decision in [0073](0073-draw-the-whole-jira-board-on-the-canvas.md)

## Context

On a Retina Mac the Jira image extended past the right and bottom edges
even though the footer fit. Emacs reported the expected size. Its Cocoa
backend [sets the image transform on the pixmap](https://github.com/emacs-mirror/emacs/blob/1c7cf2553f69aa3082b2feed7e796639dcf51e0a/src/image.c#L3426).
A [Canvas refresh](https://github.com/emacs-mirror/emacs/blob/1c7cf2553f69aa3082b2feed7e796639dcf51e0a/src/image.c#L5859-L5866)
then [replaces that pixmap](https://github.com/emacs-mirror/emacs/blob/1c7cf2553f69aa3082b2feed7e796639dcf51e0a/src/nsimage.m#L259-L264).
The replacement can display all the backing pixels at their original size.
Text scaling changes the native footer while the cards stay the same size.

## Decision

On NS and Mac frames, allocate one Canvas pixel per logical window pixel.
Other frames can use a denser backing store when they support image scaling.
Pass `:scale 1` explicitly to avoid [automatic image scaling](https://github.com/emacs-mirror/emacs/blob/1c7cf2553f69aa3082b2feed7e796639dcf51e0a/lisp/image.el#L538-L545).

Keep zoom local to the board. Fit the layout to the window, choose the
matching bitmap fonts and repaint the cached tickets. Convert input to
backing pixels once, then use the same rectangles for painting and clicks.
Trackpad gestures use the [cumulative scale Emacs sends on Cocoa](https://github.com/emacs-mirror/emacs/blob/1c7cf2553f69aa3082b2feed7e796639dcf51e0a/src/nsterm.m#L8192-L8223).

## Consequences

The Mac board trades extra pixel density for predictable bounds and a
smaller pixel buffer. A zoom change repaints the whole board. Moving between
tickets at the same zoom keeps the incremental repaint path from [0074](0074-keep-jira-board-navigation-independent-of-the-viewport.md).
Reconsider double resolution on Cocoa after a hardware test verifies all
four edges and mouse targets following repeated `canvas-refresh` calls.
