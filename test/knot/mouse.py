"""Send real mouse events on the behaviour harness's private Xvfb display."""

import ctypes as c
import os
import re
import sys
import time


def main():
    display = os.environ["DISPLAY"]
    if not re.fullmatch(r":\d+", display) or display != os.getenv("KNOT_XTEST_DISPLAY"):
        raise SystemExit("Run through the isolated knot-mouse test harness")
    x = c.CDLL("libX11.so.6")
    xt = c.CDLL("libXtst.so.6")
    x.XOpenDisplay.restype = c.c_void_p
    conn = c.c_void_p(x.XOpenDisplay(None))
    if not conn:
        raise SystemExit("Private display unavailable")
    action = sys.argv[1]
    start_x, start_y, dx, dy = map(int, sys.argv[2:])

    def move(px, py):
        assert xt.XTestFakeMotionEvent(conn, -1, px, py, 0)
        x.XSync(conn, 0)

    def button(down):
        assert xt.XTestFakeButtonEvent(conn, 4 if action == "wheel" else 1, down, 0)
        x.XSync(conn, 0)

    move(start_x, start_y)
    time.sleep(0.025)
    if action == "hover":
        x.XCloseDisplay(conn)
        return
    for _ in range(2 if action == "double" else 1):
        button(1)
        if action == "drag":
            for i in range(1, 9):
                move(start_x + dx * i // 8, start_y + dy * i // 8)
                time.sleep(0.025)
        time.sleep(0.02)
        button(0)
        time.sleep(0.04)
    x.XCloseDisplay(conn)


if __name__ == "__main__":
    main()
