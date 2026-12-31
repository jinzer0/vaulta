#!/usr/bin/python3 -I
"""Apply a local direct-distribution update to a closed Vaulta app on macOS."""
import argparse
from contextlib import contextmanager
import ctypes
import fcntl
import hashlib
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
import zipfile


GATE = Path(__file__).resolve().with_name("check-release.sh")
DITTO = ["/usr/bin/ditto", "--rsrc", "--extattr", "--qtn", "--acl"]


def verify(app, team):
    subprocess.run([GATE, app, team], check=True)


def copy_bundle(source, target):
    subprocess.run([*DITTO, source, target], check=True)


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


# macOS manages these attributes during download, policy assessment and launch.
SYSTEM_ATTRIBUTES = {"com.apple.quarantine", "com.apple.provenance", "com.apple.macl"}


def file_digest(path):
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def extract_pinned_zip(source, expected, directory):
    if not re.fullmatch("[a-fA-F0-9]{64}", expected):
        raise ValueError("Expected an independently verified ZIP SHA-256")
    if source.suffix != ".zip" or source.is_symlink() or not source.is_file():
        raise ValueError("Expected a regular release ZIP")
    directory.mkdir(mode=0o700)
    archive = directory / "release.zip"
    subprocess.run([*DITTO, source, archive], check=True)
    if file_digest(archive) != expected.lower():
        raise ValueError("Release ZIP does not match its trusted SHA-256")
    with zipfile.ZipFile(archive) as package:
        seen = set()
        for entry in package.infolist():
            name = entry.filename.removesuffix("/")
            parts = name.split("/")
            if (parts[0] not in ("Vaulta.app", "__MACOSX")
                    or any(part in ("", ".", "..") for part in parts)
                    or name in seen or "\\" in name
                    or stat.S_IFMT(entry.external_attr >> 16) not in (0, stat.S_IFDIR, stat.S_IFREG)):
                raise ValueError("Unexpected entry in pinned release ZIP")
            seen.add(name)
    subprocess.run([*DITTO, "-x", "-k", archive, directory], check=True)
    return bundle_path(directory / "Vaulta.app")


def release_snapshot(app):
    check_tree(app)
    tree = {}
    for path in (app, *app.rglob("*")):
        info = path.stat()
        names = subprocess.check_output(["/usr/bin/xattr", path]).splitlines()
        attributes = {
            name: subprocess.check_output(["/usr/bin/xattr", "-px", name, path])
            for name in names if os.fsdecode(name) not in SYSTEM_ATTRIBUTES
        }
        # ls emits extended ACL entries on separate lines after the escaped path.
        acl = subprocess.check_output(["/bin/ls", "-ldneb", path],
                                      env=dict(os.environ, LC_ALL="C")).splitlines()[1:]
        content = file_digest(path) if stat.S_ISREG(info.st_mode) else None
        tree[path.relative_to(app)] = info.st_mode, content, attributes, acl
    return tree


def verify_offline_policy(app, team):
    if not re.fullmatch("[A-Z0-9]{10}", team):
        raise ValueError("Expected a ten-character Developer Team ID")
    developer = ("anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists "
                 "and certificate leaf[field.1.2.840.113635.100.6.1.13] exists "
                 f'and certificate leaf[subject.OU] = "{team}"')
    requirement = developer + ' and identifier "dev.vaulta.experimental" and notarized'
    verify_code = ["/usr/bin/codesign", "--verify", "--strict"]
    subprocess.run([*verify_code, "--deep", "-R=" + requirement, app], check=True)
    for name in ("native-host", "vaulta"):
        subprocess.run([*verify_code, "-R=" + developer, app / "Contents/Helpers" / name], check=True)
    assessment = subprocess.run(["/usr/sbin/spctl", "--assess", "--type", "execute",
                                 "--ignore-cache", "--no-cache", "--verbose", app],
                                check=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                env=dict(os.environ, LC_ALL="C"))
    if b"source=Notarized Developer ID" not in assessment.stdout.splitlines():
        raise ValueError("Gatekeeper did not identify the bundle as Notarized Developer ID")


def verify_location(app, team, expected):
    if expected is None:
        verify(app, team)
    else:
        if release_snapshot(app) != expected:
            raise ValueError("App does not match the pinned release bundle")
        verify_offline_policy(app, team)


def remove_work(path):
    try:
        shutil.rmtree(path)
    except OSError:
        print(f"Manual cleanup required at {path}", file=sys.stderr)


def install_pinned(installed, installed_zip, installed_sha256, candidate_zip, candidate_sha256,
                   team, *, check_interrupted=lambda: None):
    root = Path(tempfile.mkdtemp(prefix="vaulta-offline-update.", dir="/private/tmp"))
    try:
        reference = extract_pinned_zip(installed_zip, installed_sha256, root / "installed")
        candidate = extract_pinned_zip(candidate_zip, candidate_sha256, root / "candidate")
        pinned = release_snapshot(reference), release_snapshot(candidate)
        check_interrupted()
        install(installed, candidate, team, pinned=pinned, check_interrupted=check_interrupted)
    finally:
        remove_work(root)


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


def install(installed, candidate, team, *, pinned=None, check_interrupted=lambda: None):
    current_pin, candidate_pin = (None, None) if pinned is None else pinned
    installed = bundle_path(installed)
    candidate = bundle_path(candidate)
    if (installed.samefile(candidate)
            or any(installed.samefile(p) for p in candidate.parents)
            or any(candidate.samefile(p) for p in installed.parents)):
        raise ValueError("Overlapping bundles")
    with lock_directory(installed.parent):
        check_tree(installed)
        verify_location(installed, team, current_pin)
        check_interrupted()
        current, build = version(installed)
        check_tree(candidate)
        work = Path(tempfile.mkdtemp(prefix=".vaulta-update-", dir=installed.parent))
        staged = work / "Vaulta.app"
        cleanup = True
        try:
            copy_bundle(candidate, staged)
            check_tree(bundle_path(staged))
            verify_location(staged, team, candidate_pin)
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
                verify_location(installed, team, candidate_pin)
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
                remove_work(work)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("installed", type=Path)
    parser.add_argument("candidate", type=Path, help="Candidate .app, or pinned candidate ZIP")
    parser.add_argument("team", help="Expected Developer Team ID from a trusted source")
    parser.add_argument("--offline-pinned", nargs=3,
                        metavar=("INSTALLED_ZIP", "INSTALLED_SHA256", "CANDIDATE_SHA256"),
                        help="Use two release ZIPs with independently trusted, prevalidated SHA-256 digests")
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
        if args.offline_pinned is None:
            install(args.installed, args.candidate, args.team, check_interrupted=check_interrupted)
        else:
            installed_zip, installed_sha, candidate_sha = args.offline_pinned
            install_pinned(args.installed, Path(installed_zip), installed_sha, args.candidate,
                           candidate_sha, args.team, check_interrupted=check_interrupted)
    except (subprocess.CalledProcessError, SystemExit) as error:
        if interrupted_by is not None:
            print(f"Update interrupted by {signal.Signals(interrupted_by).name}", file=sys.stderr)
            sys.exit(128 + interrupted_by)
        if isinstance(error, subprocess.CalledProcessError):
            sys.exit(f"Update failed: {error}")
        raise
    except (OSError, RuntimeError, ValueError, plistlib.InvalidFileException, zipfile.BadZipFile) as error:
        sys.exit(f"Update failed: {error}")


if __name__ == "__main__":
    main()
