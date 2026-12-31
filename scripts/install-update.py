#!/usr/bin/python3 -I
"""Apply a local direct-distribution update to a closed Vaulta app on macOS."""
import argparse
from contextlib import contextmanager
import ctypes
import fcntl
import os
from pathlib import Path
import plistlib
import re
import shutil
import signal
import stat
import subprocess
import sys
import tempfile


GATE = Path(__file__).resolve().with_name("check-release.sh")


def verify(app, team):
    subprocess.run([GATE, app, team], check=True)


def copy_bundle(source, target):
    subprocess.run(["/usr/bin/ditto", source, target], check=True)


def swap(a, b):
    # Darwin <sys/stdio.h>. No two-rename fallback with a missing app window.
    rename = ctypes.CDLL(None, use_errno=True).renamex_np
    rename.argtypes = [ctypes.c_char_p, ctypes.c_char_p, ctypes.c_uint]
    rename.restype = ctypes.c_int
    RENAME_SWAP = 0x00000002
    if rename(os.fsencode(a), os.fsencode(b), RENAME_SWAP) != 0:
        number = ctypes.get_errno()
        raise OSError(number, os.strerror(number))


def bundle_path(path):
    if path.suffix != ".app" or path.is_symlink() or not path.is_dir():
        raise ValueError("Expected a regular .app directory")
    return path.resolve(strict=True)


def check_tree(path):
    # This distribution contains no symlinks, shared inodes or mounted subtrees.
    device = path.stat().st_dev

    def visit(directory):
        with os.scandir(directory) as entries:
            for entry in entries:
                info = entry.stat(follow_symlinks=False)
                if info.st_dev != device:
                    raise ValueError("Unexpected mount inside app")
                if stat.S_ISDIR(info.st_mode):
                    visit(entry.path)
                elif not stat.S_ISREG(info.st_mode) or info.st_nlink != 1:
                    raise ValueError("Unexpected link or special file in app")

    visit(path)


def version(app):
    with (app / "Contents/Info.plist").open("rb") as file:
        info = plistlib.load(file)
    if (not isinstance(info, dict)
            or info.get("CFBundleIdentifier") != "dev.vaulta.experimental"
            or info.get("CFBundleExecutable") != "Vaulta"
            or info.get("CFBundlePackageType") != "APPL"):
        raise ValueError("Unexpected bundle identity")
    release = info.get("CFBundleShortVersionString")
    build = info.get("CFBundleVersion")
    component = r"(?:0|[1-9][0-9]{0,8})"
    if (not isinstance(release, str)
            or not re.fullmatch(rf"{component}\.{component}\.{component}", release)
            or not isinstance(build, str) or not re.fullmatch(r"[1-9][0-9]{0,8}", build)):
        raise ValueError("Invalid release version or build number")
    return tuple(map(int, release.split("."))), int(build)


@contextmanager
def lock_directory(directory):
    # The parent inode stays put even as the app inodes are exchanged.
    parent = os.open(directory, os.O_RDONLY | os.O_DIRECTORY)
    try:
        fcntl.flock(parent, fcntl.LOCK_EX | fcntl.LOCK_NB)
        yield
    finally:
        os.close(parent)


def install(installed, candidate, team, *, check_interrupted=lambda: None):
    installed = bundle_path(installed)
    candidate = bundle_path(candidate)
    if (installed.samefile(candidate)
            or any(installed.samefile(p) for p in candidate.parents)
            or any(candidate.samefile(p) for p in installed.parents)):
        raise ValueError("Overlapping bundles")
    with lock_directory(installed.parent):
        check_tree(installed)
        verify(installed, team)
        check_interrupted()
        current, build = version(installed)
        check_tree(candidate)
        work = Path(tempfile.mkdtemp(prefix=".vaulta-update-", dir=installed.parent))
        staged = work / "Vaulta.app"
        cleanup = True
        try:
            copy_bundle(candidate, staged)
            check_tree(bundle_path(staged))
            verify(staged, team)
            proposed, next_build = version(staged)
            if proposed < current or next_build <= build:
                raise ValueError("Update would downgrade or replay a build")
            check_interrupted()
            # From this point a signal must never cause cleanup of the old app.
            cleanup = False
            try:
                swap(installed, staged)
            except OSError:
                cleanup = True
                raise
            try:
                check_interrupted()
                verify(installed, team)
                # A successful final interruption check commits the verified candidate.
                check_interrupted()
            except BaseException:
                try:
                    swap(installed, staged)
                except OSError as error:
                    raise RuntimeError(f"Rollback failed. Previous app retained at {staged}") from error
                cleanup = True
                raise
            cleanup = True
        finally:
            if cleanup:
                try:
                    shutil.rmtree(work)
                except OSError:
                    print(f"Manual cleanup required at {work}", file=sys.stderr)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("installed", type=Path)
    parser.add_argument("candidate", type=Path)
    parser.add_argument("team", help="Expected Developer Team ID from a trusted source")
    args = parser.parse_args()
    interrupted_by = None

    def defer_interruption(signum, _frame):
        nonlocal interrupted_by
        # Raise only at checkpoints, when the current location of each app is known.
        if interrupted_by is None:
            interrupted_by = signum

    def check_interrupted():
        if interrupted_by is not None:
            raise SystemExit(128 + interrupted_by)

    signal.signal(signal.SIGINT, defer_interruption)
    signal.signal(signal.SIGTERM, defer_interruption)
    try:
        install(args.installed, args.candidate, args.team, check_interrupted=check_interrupted)
    except SystemExit:
        print(f"Update interrupted by {signal.Signals(interrupted_by).name}", file=sys.stderr)
        raise
    except (OSError, RuntimeError, ValueError, plistlib.InvalidFileException,
            subprocess.CalledProcessError) as error:
        sys.exit(f"Update failed: {error}")


if __name__ == "__main__":
    main()
