#!/bin/bash -p
# From a trusted kit, run scripts/test-device-offline.sh --check-kit while online.
# Before scripts/test-device-offline.sh, turn Wi-Fi off, unplug network cables,
# disconnect VPNs and disable other uplinks manually. Stay disconnected throughout.
# Route snapshots are supporting evidence only. They cannot prove isolation.
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin LC_ALL=C
unset CDPATH
umask 077
cd -P "$(dirname "$0")/.."
exec /usr/bin/python3 -I -B - "$@" <<'PY'
import argparse
from contextlib import redirect_stdout
import hashlib
import os
from pathlib import Path
import platform
import plistlib
import re
import shutil
import stat
import subprocess
import sys
import tempfile
import time
import zipfile

TEAM = "397452Z366"
ARCHIVE_DIGESTS = {
    1: "5bfeb844614d4e55713e3a62761be3925ebe96128544e6040507d89021a27135",
    2: "bb57aac2c22a5259fe3b339cd9ba6ef6468eb61de434768c4f4de68a1ee36ca4",
    3: "281f319c8b5e0b3e1d749854d21e46c689ea56d0cb862796b87ac7889944cfed",
    4: "0abf4bff189c8330cc57ff2b4eaff5337c69552dfc72fd56b20599cf9af5b2ff",
    5: "0a2a4708fff8b3f0bf4a6977293d71d0909e43918802373119d382e33db074c2",
    6: "660b97193aef4570cdb934fa9e58ac0f721739f3127f0903e5ae8893df5ef184",
    7: "18c5606bab3f785a2e17be3c6c7cec79e1d626618012c2321196344470828b0d",
    8: "1cfea45268449716dab5e09d5982f15ddc91ba112d35eb91096ab1522d1d984b",
    9: "6bdf1d925f0113453330b5c314a04817450712fe735532d02ca2b227a7b34fb2",
    10: "7a43862da3d332b0a60f3f0162c54b9ac29e0d52e9d570f807f1523c1658b4b0",
    11: "ec9edfd5a2e5f0e7f41ef4dfdf084175b660a582de093dad17e1df4e802b7337",
    12: "df9cd531d4d42cfbb287f37ddbf7986c2c440ba7e8afa97967c38daf25595e4c",
}
ARCHIVE_PAIRS = {
    "1-2": (1, 2),
    "3-4": (3, 4),
    "4-5": (4, 5),
    "5-6": (5, 6),
    "6-7": (6, 7),
    "8-9": (8, 9),
    "9-10": (9, 10),
    "10-11": (10, 11),
    "11-12": (11, 12),
}
GATE = Path("scripts/check-release.sh")
UPDATE = Path("scripts/test-signed-update.py")
SCRIPTS = [GATE, UPDATE, Path("scripts/install-update.py"), Path("scripts/test-device-offline.sh")]
NOTICE = ("Manually turn off Wi-Fi, unplug network cables, disconnect VPNs and disable "
          "other uplinks before testing. Stay disconnected throughout. Before/after "
          "default routes are supporting evidence only and cannot prove isolation.")


def require(ok, message):
    if not ok:
        raise ValueError(message)


def preflight(releases, mode="full"):
    version = subprocess.check_output(["sw_vers", "-productVersion"], text=True).strip()
    build = subprocess.check_output(["sw_vers", "-buildVersion"], text=True).strip()
    arch = platform.machine()
    require(sys.platform == "darwin" and int(version.split(".")[0]) >= 14 and arch == "arm64",
            f"Requires native Apple Silicon macOS 14+ (found {version} {arch})")
    tools = ["ditto", "xattr", "netstat"]
    if mode != "stage":
        tools.extend(["codesign", "spctl"])
    if mode == "full":
        tools.extend(["xcrun", "mktemp", "find", "rm"])
    for tool in tools:
        require(shutil.which(tool), f"Missing tool: {tool}")
    if mode == "full":
        subprocess.run(["xcrun", "--find", "stapler"], check=True, stdout=subprocess.DEVNULL)
    manifest = Path("SHA256SUMS.txt")
    require(not Path("scripts").is_symlink(), "Unexpected scripts symlink")
    archive_digests = {path: digest for _, path, digest in releases}
    files = {str(path): path for path in [*archive_digests, *SCRIPTS]}
    for path in [manifest, *files.values()]:
        require(not path.is_symlink() and path.is_file() and os.access(path, os.R_OK),
                f"Missing or unsafe kit file: {path}")
        if path in SCRIPTS:
            require(os.access(path, os.X_OK), f"Script needs execute permission: {path}")

    checked = set()
    for line in manifest.read_text(encoding="utf-8").splitlines():
        if not line.strip():
            continue
        match = re.fullmatch(r"([a-fA-F0-9]{64}) [ *](?:\./)?(.+)", line)
        require(match and match[2] in files, "Invalid or unexpected SHA256SUMS.txt entry")
        path = files[match[2]]
        require(path not in checked, f"Duplicate digest: {path}")
        digest = hashlib.sha256()
        with path.open("rb") as stream:
            for chunk in iter(lambda: stream.read(1024 * 1024), b""):
                digest.update(chunk)
        actual = digest.hexdigest()
        require(actual == match[1].lower(), f"Digest mismatch: {path}")
        if path in archive_digests:
            require(actual == archive_digests[path], f"Digest differs from recorded notarized ZIP: {path}")
        checked.add(path)
        print(f"SHA256 {actual}  {path}")
    for path in files.values():
        require(path in checked, f"Missing digest: {path}")
    print(f"Kit checked on macOS {version} ({build}) {arch}, Team ID {TEAM}", flush=True)


def routes(stage, log):
    # Include interface-scoped defaults. Record only defaults, not local peers.
    problems = []
    for family in ("inet", "inet6"):
        result = subprocess.run(["netstat", "-rn", "-f", family], capture_output=True, text=True)
        rows = [line.split() for line in result.stdout.splitlines() if line.strip()]
        if result.returncode or result.stderr or not any(r[:2] == ["Destination", "Gateway"] for r in rows):
            status = "unknown (netstat failed or missing route table)"
            problems.append(family)
        else:
            defaults = [r for r in rows if r[0] in ("default", "0/0", "0.0.0.0/0", "::/0")]
            status = f"{len(defaults)} present" if defaults else "none"
            if defaults:
                problems.append(family)
        print(f"{time.time():.0f} {stage} {family} default: {status}", file=log, flush=True)
    require(not problems, "Cannot confirm absence of default routes: " + ", ".join(problems))


def extract(archive, build, expected_digest, root, log):
    directory = Path(tempfile.mkdtemp(prefix=f"build{build}-", dir=root))
    staged = directory / "release.zip"
    shutil.copyfile(archive, staged)
    digest = hashlib.sha256()
    with staged.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    require(digest.hexdigest() == expected_digest, f"Staged ZIP differs from pinned release: {archive}")
    # Only the flat release layout plus ditto's AppleDouble metadata is expected.
    with zipfile.ZipFile(staged) as package:
        for item in package.infolist():
            name = item.filename.rstrip("/")
            parts = name.split("/")
            require(parts[0] in ("Vaulta.app", "__MACOSX")
                    and not any(p in ("", ".", "..") for p in parts)
                    and stat.S_IFMT(item.external_attr >> 16) in (0, stat.S_IFREG, stat.S_IFDIR),
                    f"Unsafe ZIP entry in {archive}")
    subprocess.run(["ditto", "-x", "-k", staged, directory], check=True, stdout=log,
                   stderr=subprocess.STDOUT)
    staged.unlink()
    app = directory / "Vaulta.app"
    require(app.is_dir() and not app.is_symlink(), f"Missing extracted app in {archive}")
    quarantine = f"0083;{int(time.time()):x};VaultaDeviceKit;"
    subprocess.run(["xattr", "-w", "com.apple.quarantine", quarantine, app], check=True)
    with (app / "Contents/Info.plist").open("rb") as stream:
        info = plistlib.load(stream)
    require((info.get("CFBundleShortVersionString"), info.get("CFBundleVersion"))
            == ("0.1.0", str(build)), f"Unexpected version in {archive}")
    return app


def check_launch_policy(app, log):
    subprocess.run(["codesign", "--verify", "--strict", "--deep", app],
                   check=True, stdout=log, stderr=subprocess.STDOUT)
    result = subprocess.run(["spctl", "--assess", "--type", "execute", "--ignore-cache",
                             "--no-cache", "--verbose", app],
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    print(result.stdout, end="", file=log, flush=True)
    require(result.returncode == 0 and "source=Notarized Developer ID" in result.stdout.splitlines(),
            f"Gatekeeper did not accept the downloaded app as Notarized Developer ID: {app}")


def main():
    parser = argparse.ArgumentParser(prog="test-device-offline.sh", description=NOTICE)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--check-kit", dest="mode", action="store_const", const="check",
                      help="Online-safe file, digest, host and tool checks only")
    mode.add_argument("--stage", dest="mode", action="store_const", const="stage",
                      help="Extract quarantined apps for manual first launch without assessing them")
    mode.add_argument("--gatekeeper-only", dest="mode", action="store_const", const="gatekeeper",
                      help="Assess quarantined apps without running release or update checks")
    mode.add_argument("--offline-pinned", dest="mode", action="store_const", const="pinned",
                      help="Test update and rollback using the pinned prevalidated ZIP pair")
    parser.set_defaults(mode="full")
    parser.add_argument("--pair", choices=ARCHIVE_PAIRS, default="1-2",
                        help="Pinned old-new build pair (default: 1-2)")
    parser.add_argument("--build", type=int, help="Extract only this build in stage or Gatekeeper mode")
    args = parser.parse_args()
    if args.build is not None:
        if args.mode not in ("stage", "gatekeeper"):
            parser.error("--build requires --stage or --gatekeeper-only")
        if args.build not in ARCHIVE_PAIRS[args.pair]:
            parser.error("--build must belong to the selected pair")
    releases = [(build, Path(f"Vaulta-0.1.0-build{build}-arm64.zip"), ARCHIVE_DIGESTS[build])
                for build in ARCHIVE_PAIRS[args.pair]]
    if args.mode == "check":
        preflight(releases)
        print("VAULTA_KIT_CHECK=PASS")
        return

    print(NOTICE, flush=True)
    root = Path(tempfile.mkdtemp(prefix="vaulta-device-", dir="/private/tmp"))
    result = root / "result.log"
    status = {
        "stage": "VAULTA_DEVICE_STAGE",
        "gatekeeper": "VAULTA_DEVICE_GATEKEEPER",
        "full": "VAULTA_DEVICE_OFFLINE",
        "pinned": "VAULTA_DEVICE_PINNED_OFFLINE",
    }[args.mode]
    print(f"Result log: {result}", flush=True)
    with result.open("x", encoding="utf-8") as log:
        phase = "kit preflight"
        print(NOTICE, file=log)
        try:
            with redirect_stdout(log):
                preflight(releases, mode=args.mode)
            phase = "initial routes"
            routes("before", log)
            phase = "ZIP extraction"
            apps = {build: extract(path, build, digest, root, log) for build, path, digest in releases
                    if args.build is None or args.build == build}
            paths = "\n".join(f"Build {build}: {app}" for build, app in apps.items())
            print(paths, file=log, flush=True)
            print(paths, flush=True)
            if args.mode != "stage":
                phase = "Gatekeeper execution assessment"
                for app in apps.values():
                    check_launch_policy(app, log)
            if args.mode in ("full", "pinned"):
                # Preserve the policy result if a later update check fails.
                print("VAULTA_DEVICE_GATEKEEPER=PASS", file=log, flush=True)
                print("VAULTA_DEVICE_GATEKEEPER=PASS", flush=True)
                options = []
                if args.mode == "full":
                    for build, app in apps.items():
                        phase = f"release validation for build {build}"
                        subprocess.run([GATE, app, TEAM], check=True, stdout=log,
                                       stderr=subprocess.STDOUT)
                else:
                    (_, old_zip, old_sha), (_, new_zip, new_sha) = releases
                    options = ["--offline-pinned", old_zip, old_sha, new_zip, new_sha]
                phase = "update and rollback"
                old, new = apps.values()
                subprocess.run([UPDATE, old, new, TEAM, *options], check=True, stdout=log,
                               stderr=subprocess.STDOUT)
        except (Exception, KeyboardInterrupt) as error:
            primary_error = error
        else:
            primary_error = None
        try:
            routes("after", log)
        except (Exception, KeyboardInterrupt) as error:
            if primary_error is None:
                phase = "final routes"
                primary_error = error
            else:
                print(f"FAIL checking final routes: {error}", file=log, flush=True)
        if primary_error is not None:
            detail = "interrupted" if isinstance(primary_error, KeyboardInterrupt) else str(primary_error)
            print(f"FAIL during {phase}: {detail}", file=log, flush=True)
            print(f"{status}=FAIL", file=log, flush=True)
            print(f"{status}=FAIL", flush=True)
            if isinstance(primary_error, KeyboardInterrupt):
                sys.exit(f"Interrupted during {phase}. See {result}")
            raise primary_error
        summary = f"{status}=PASS"
        print(summary, file=log)
    print(summary)


if __name__ == "__main__":
    try:
        main()
    except Exception as error:
        sys.exit(f"FAIL: {error}")
PY
