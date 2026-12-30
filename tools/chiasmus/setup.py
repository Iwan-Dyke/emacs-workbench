"""Build the pinned reader alongside the current one. Explicit setup only."""

import fcntl
from pathlib import Path
import shutil
import subprocess
import sys


ROOT = Path(__file__).resolve().parent
STAGE = ROOT / ".setup-trace"
LIVE = ROOT / "node_modules"
PREVIOUS = STAGE / "previous"


def run(status, *args):
    if subprocess.run(args, cwd=STAGE).returncode:
        raise SystemExit(status)


def clear_stage():
    """Roll back an interrupted swap, then remove only our own temporary tree."""
    if not STAGE.exists():
        return
    if STAGE.is_symlink() or not (STAGE / ".workbench").is_file() or PREVIOUS.is_symlink():
        sys.exit("Refusing to replace an unrecognised .setup-trace directory.")
    if PREVIOUS.exists() and not LIVE.exists():
        PREVIOUS.rename(LIVE)
    shutil.rmtree(STAGE)


def install():
    if LIVE.is_symlink():
        sys.exit("Refusing to replace a linked node_modules.")
    clear_stage()
    STAGE.mkdir(mode=0o700)
    (STAGE / ".workbench").touch()
    try:
        for name in ("package.json", "package-lock.json", "register.mjs", "dispatch.mjs"):
            shutil.copyfile(ROOT / name, STAGE / name)
        run(77, "npm", "ci", "--engine-strict", "--ignore-scripts", "--omit=optional",
            "--no-audit", "--no-fund")
        run(78, "npm", "rebuild", "tree-sitter-elisp")
        run(67, "node", "--input-type=module", "-e",
            'import { verifyElisp } from "./register.mjs"; await verifyElisp()')
        if LIVE.exists():
            LIVE.rename(PREVIOUS)
        (STAGE / "node_modules").rename(LIVE)
    finally:
        clear_stage()


def main():
    for name in ("npm", "make", "c++"):
        if not shutil.which(name):
            print("Missing build tool:", name, file=sys.stderr)
            return 75 if name == "npm" else 76
    # Both profiles may share an installation. The OS releases this lock even
    # if Emacs kills the helper during a timeout or the machine loses power.
    with (ROOT / "package-lock.json").open("rb") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            print("Another Chiasmus setup is running.", file=sys.stderr)
            return 79
        install()
    print("Chiasmus is ready.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
