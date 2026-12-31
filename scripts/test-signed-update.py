#!/usr/bin/python3 -I
"""Exercise a signed Vaulta upgrade and real post-swap rejection on disposable copies.

Run on a network-isolated Mac for offline testing. The production release
gate invokes macOS trust services. No app is launched or signed here.
"""
import argparse
import hashlib
import importlib.util
from pathlib import Path
import re
import subprocess
import sys
import tempfile
from unittest.mock import patch


SCRIPT = Path(__file__).resolve().with_name("install-update.py")
SCENARIOS = ("upgrade", "rollback")
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("install_update", SCRIPT)
update = importlib.util.module_from_spec(spec)
spec.loader.exec_module(update)


def require(condition, message):
    if not condition:
        raise AssertionError(message)


def identity(path):
    info = path.stat()
    return info.st_dev, info.st_ino


def snapshot(app, source=False):
    update.check_tree(update.bundle_path(app))
    tree = {}

    def visit(path):
        info = path.stat()
        digest = None
        if path.is_dir():
            for child in path.iterdir():
                visit(child)
        else:
            checksum = hashlib.sha256()
            with path.open("rb") as stream:
                for block in iter(lambda: stream.read(1024 * 1024), b""):
                    checksum.update(block)
            digest = checksum.digest()
        original = (identity(path), info.st_mtime_ns, info.st_ctime_ns) if source else None
        tree[path.relative_to(app)] = (info.st_mode, digest, original)

    visit(app)
    return tree


def exercise_rollback(installed, candidate, team, expected):
    original = identity(installed)
    verify = update.verify
    calls = []
    staged = None
    rejection = None

    def inspect(app, supplied_team):
        nonlocal staged, rejection
        require(supplied_team == team, "Unexpected verifier team")
        calls.append(app)
        if len(calls) == 1:
            require(app == installed and identity(app) == original, "Wrong initial app")
            return verify(app, supplied_team)
        if len(calls) == 2:
            require(app.parent.parent == installed.parent
                    and app.parent.name.startswith(".vaulta-update-")
                    and app.name == "Vaulta.app" and app.resolve() == app,
                    "Expected private staged app")
            verify(app, supplied_team)
            staged = identity(app)
            require(staged not in (original, identity(candidate)), "Expected distinct copy")
            return

        require(len(calls) == 3 and app == installed and app.resolve() == installed
                and identity(app) == staged and identity(calls[1]) == original,
                "Expected verified staged app and original to have exchanged places")
        require(snapshot(app) == expected and update.version(app) == update.version(candidate),
                "Unexpected installed candidate before tampering")
        helper = app / "Contents/Helpers/native-host"
        # Change a signed page past the Mach-O header, preserving size and mode.
        with helper.open("r+b") as stream:
            stream.seek(4096)
            byte = stream.read(1)
            require(len(byte) == 1, "Unexpectedly short native-host")
            stream.seek(4096)
            require(stream.write(bytes([byte[0] ^ 1])) == 1, "Tamper write failed")

        try:
            verify(app, supplied_team)
        except subprocess.CalledProcessError as error:
            require(error.returncode == 1 and error.cmd == [update.GATE, app, team],
                    "Unexpected release gate failure")
            result = subprocess.run(["/usr/bin/codesign", "--verify", "--strict", helper])
            require(result.returncode == 1, "Expected invalid helper signature")
            rejection = error
            raise
        raise AssertionError("Release gate accepted the modified helper")

    with patch.object(update, "verify", inspect):
        try:
            update.install(installed, candidate, team)
        except subprocess.CalledProcessError as error:
            if error is not rejection:
                raise
        else:
            raise AssertionError("Updater did not propagate final verification failure")
    require(len(calls) == 3 and identity(installed) == original,
            "Rollback did not restore the original directory")


def exercise(root, old, new, team, scenarios):
    current, proposed = update.version(old), update.version(new)
    require(proposed[0] >= current[0] and proposed[1] > current[1],
            "Candidate needs a nondecreasing release and strictly higher build")
    before, after = snapshot(old), snapshot(new)
    candidate = root / "Candidate.app"
    update.copy_bundle(new, candidate)
    require(snapshot(candidate) == after, "Candidate copy differs from source")

    for scenario in scenarios:
        directory = root / scenario
        directory.mkdir()
        installed = directory / "Vaulta.app"
        update.copy_bundle(old, installed)
        require(snapshot(installed) == before, "Initial install differs from source")
        sentinel = directory / "Synthetic.kdbx"
        data = b"synthetic adjacent vault\x00\xff"
        sentinel.write_bytes(data)
        marker = sentinel.stat()

        if scenario == "upgrade":
            subprocess.run([SCRIPT, installed, candidate, team], check=True)
            expected, version = after, proposed
        else:
            print("Expecting signature rejection for modified native-host", flush=True)
            exercise_rollback(installed, candidate, team, after)
            expected, version = before, current

        require(update.version(installed) == version, "Unexpected release or build")
        require(snapshot(installed) == expected, "Installed tree differs from expected")
        update.verify(installed, team)
        require(set(directory.iterdir()) == {installed, sentinel}, "Unexpected staging residue")
        info = sentinel.lstat()
        require((info.st_ino, info.st_mode, info.st_ctime_ns) ==
                (marker.st_ino, marker.st_mode, marker.st_ctime_ns)
                and sentinel.read_bytes() == data, "Adjacent vault changed")
        require(snapshot(candidate) == after, "Candidate changed")
        print(f"PASS {scenario} (installed build {version[1]})", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("original", type=Path, help="Signed and stapled lower-build .app")
    parser.add_argument("candidate", type=Path, help="Signed and stapled higher-build .app")
    parser.add_argument("team", help="Independently trusted Developer Team ID")
    parser.add_argument("--scenario", choices=SCENARIOS, help="Run only this scenario (default: both)")
    args = parser.parse_args()
    if sys.platform != "darwin" or not re.fullmatch("[A-Z0-9]{10}", args.team):
        parser.error("Requires macOS and a ten-character Developer Team ID")
    old, new = map(update.bundle_path, (args.original, args.candidate))
    sources = {app: snapshot(app, source=True) for app in (old, new)}
    scenarios = (args.scenario,) if args.scenario else SCENARIOS
    try:
        with tempfile.TemporaryDirectory(prefix="vaulta-signed-", dir="/private/tmp") as tmp:
            exercise(Path(tmp).resolve(), old, new, args.team, scenarios)
    finally:
        for app, original in sources.items():
            require(snapshot(app, source=True) == original, f"Source changed: {app}")
    print("PASS source artifacts unchanged")


if __name__ == "__main__":
    main()
