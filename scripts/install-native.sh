#!/usr/bin/env bash
# Install only the selected macOS browser's per-user native messaging manifest.
set -euo pipefail
cd "$(dirname "$0")/.."
exec python3 - "$@" <<'PY'
from pathlib import Path
import json, os, signal, stat, sys, tempfile

paths = {
    "firefox": "Mozilla",
    "chrome": "Google/Chrome",
    "chromium": "Chromium",
    "edge": "Microsoft Edge",
    "brave": "BraveSoftware/Brave-Browser",
    "vivaldi": "Vivaldi",
}
browser = sys.argv[1] if len(sys.argv) >= 2 else ""
action = sys.argv[2] if len(sys.argv) >= 3 else "install"
shared = browser == "brave" and sys.argv[3:] == ["--share-with-chrome"]
if (browser not in paths or action not in ("install", "remove", "status")
        or (sys.argv[3:] and not shared)):
    sys.exit("Usage: scripts/install-native.sh <chrome|chromium|edge|brave|vivaldi|firefox> "
             "[install|remove|status] [--share-with-chrome (Brave only)]")

# BraveMainDelegate::PreSandboxStartup overrides DIR_USER_NATIVE_MESSAGING
# on macOS. Keep the old private directory reachable for cleanup only.
if browser == "brave" and not shared:
    message = ("Brave uses Chrome's NativeMessagingHosts on macOS. Both browsers can "
               "access the same host. Use brave " + action + " --share-with-chrome.")
    if action != "remove":
        sys.exit(message)
    print("Removing only the legacy Brave manifest. " + message, file=sys.stderr)
elif browser == "chrome" or shared:
    print("Chrome and Brave share this host on macOS. Removal affects both browsers.",
          file=sys.stderr)

helper = Path(os.environ.get("VAULTA_NATIVE_HOST", "dist/Vaulta.app/Contents/Helpers/native-host"))
try:
    # Python 3.13+ tolerates symlink loops in non-strict resolution.
    try:
        helper = helper.resolve(strict=True)
    except FileNotFoundError:
        # Keep the canonical path for removal after the helper is deleted.
        helper = helper.resolve()
except (OSError, RuntimeError):
    sys.exit("Cannot resolve the native host path. Existing configuration preserved.")
home = Path(os.environ.get("HOME", ""))
if not home.is_absolute():
    sys.exit("An absolute HOME is required.")
directory = home / "Library/Application Support" / paths["chrome" if shared else browser] / "NativeMessagingHosts"
name = "local.vaulta.connector"
manifest = Path(name + ".json")
data = {"name": name, "description": "Vaulta browser connector", "path": str(helper), "type": "stdio"}
if browser == "firefox":
    data["allowed_extensions"] = ["vaulta@vaulta.local"]
else:
    data["allowed_origins"] = ["chrome-extension://nogghgfkkepcmjpkgckkhjnofnnknmpg/"]
standard = json.dumps(data, indent=2).encode()
# Distinct descriptions identify which command can remove the registration.
# Always compare the entire manifest, including the helper path and origin.
brave = json.dumps(dict(data, description="Vaulta browser connector (Brave, shared with Chrome)"),
                   indent=2).encode()
expected = brave if shared else standard


def cancel(signum, frame):
    raise KeyboardInterrupt


def enter_directory(create):
    # Pin each component before continuing. A redirected profile must never
    # register or remove a connector in another browser's directory.
    os.chdir(home)
    for part in directory.relative_to(home).parts:
        if create:
            Path(part).mkdir(exist_ok=True)
        try:
            fd = os.open(part, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
        except FileNotFoundError:
            if create:
                # The new directory disappeared. We are still in its parent.
                raise
            return False
        try:
            os.fchdir(fd)
        finally:
            os.close(fd)
    return True


def matches(identity, content=expected):
    # A writer can edit the same inode as well as replace the directory entry.
    current = manifest.lstat()
    if (not stat.S_ISREG(current.st_mode) or current.st_size != len(content)
            or not os.path.samestat(identity, current)):
        return False
    fd = os.open(manifest, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    with os.fdopen(fd, "rb") as file:
        return (os.path.samestat(identity, os.fstat(fd))
                and file.read(len(content) + 1) == content
                and os.path.samestat(identity, manifest.lstat()))


def publish():
    with tempfile.NamedTemporaryFile(dir=".") as temp:
        temp.write(expected)
        temp.flush()
        os.fsync(temp.fileno())
        identity = os.fstat(temp.fileno())
        try:
            os.link(temp.name, manifest)
            print(directory / manifest, flush=True)
        except BaseException:
            # Never undo a competing writer's publication or replacement.
            try:
                if matches(identity):
                    manifest.unlink()
            except FileNotFoundError:
                pass
            raise


def main():
    ready = helper.is_file() and os.access(helper, os.X_OK)
    if action == "install" and not ready:
        sys.exit("Native host unavailable. Build the app with scripts/build-app.sh first.")
    installed = None
    if enter_directory(action == "install"):
        try:
            installed = manifest.lstat()
        except FileNotFoundError:
            pass
    owner = browser
    if installed and not matches(installed):
        if shared and matches(installed, standard):
            owner = "chrome"
            if action == "remove":
                print("Chrome manifest preserved. Brave still has access. Revoke pairings in Vaulta.")
                return
            print("Reusing the existing Chrome manifest.", file=sys.stderr)
        elif browser == "chrome" and matches(installed, brave):
            owner = "brave"
            if action != "status":
                sys.exit("Brave owns this shared manifest. Use brave remove --share-with-chrome first.")
        else:
            sys.exit("Unrecognized manifest. Existing configuration preserved.")
    if action == "status":
        if not installed:
            sys.exit("Manifest unavailable.")
        if not ready:
            sys.exit("Native host unavailable.")
        if shared or browser == "chrome":
            print("Shared by Chrome and Brave. Managed by " + owner + ".")
        print("Ready (manifest and executable only, browser connection untested)")
    elif action == "remove":
        if installed:
            if not matches(installed):
                sys.exit("Manifest changed. Removal cancelled.")
            manifest.unlink()
        print("Manifest absent. Revoke existing browser pairings in Vaulta.")
    elif installed:
        print(directory / manifest)
    else:
        publish()


for sig in (signal.SIGTERM, signal.SIGHUP, signal.SIGINT):
    signal.signal(sig, cancel)
try:
    main()
except KeyboardInterrupt:
    sys.exit("Native messaging setup cancelled.")
except OSError:
    sys.exit("Native messaging setup failed. Check the selected browser with status.")
PY
