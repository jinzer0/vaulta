"""Collect the license and attribution files shipped with normal dependencies."""
from collections import defaultdict
from pathlib import Path
import json
import re
import subprocess
import sys

from licenses import ROOT, REVIEWED, inventory

LICENSES_PATH = ROOT / "packaging/licenses"
NPM_LICENSES = {"wxt 0.21.5": LICENSES_PATH / "wxt-0.21.5.txt"}


def texts(folder, *, missing_license=None):
    paths = sorted(path for path in folder.iterdir()
                   if path.is_file() and not path.is_symlink()
                   and path.name.lower().startswith(("license", "licence", "notice",
                                                     "copyright", "copying")))
    # Attribution alone cannot replace a missing license, including for local patches.
    if not any(p.name.lower().startswith(("license", "licence", "copying")) for p in paths):
        if missing_license is None:
            vcs = folder / ".cargo_vcs_info.json"
            commit = json.loads(vcs.read_text())["git"]["sha1"] if vcs.is_file() else ""
            if not re.fullmatch("[0-9a-f]{40}", commit):
                raise ValueError(f"Missing license text for {folder.name}")
            missing_license = LICENSES_PATH / (commit + ".txt")
        paths.append(missing_license)
    contents = [path.read_text(encoding="utf-8").strip() for path in paths]
    if not contents or not all(contents):
        raise ValueError(f"Missing license text for {folder.name}")
    return contents


def notices(platform):
    licenses = defaultdict(set)
    if platform == "macos":
        data = json.loads(subprocess.check_output(
            ["cargo", "metadata", "--format-version", "1", "--locked",
             "--filter-platform", "aarch64-apple-darwin"], cwd=ROOT))
        paths = {}
        for package in data["packages"]:
            folder = Path(package["manifest_path"]).resolve().parent
            if not package["source"] and not folder.is_relative_to(ROOT / "vendor"):
                continue
            key = package["name"] + " v" + package["version"]
            if paths.setdefault(key, folder) != folder:
                raise ValueError(f"Ambiguous source for {key}")
    for product, packages in sorted(inventory().items()):
        if product == "extension-build" or (product == "extension") != (platform == "extension"):
            continue
        for package, expression in sorted(packages):
            if expression not in REVIEWED:
                raise ValueError(f"Unreviewed license expression in {package}")
            if product == "extension":
                name, version = package.rsplit(" ", 1)
                source = ROOT / "apps/extension/node_modules" / name
                if json.loads((source / "package.json").read_text())["version"] != version:
                    raise ValueError(f"Install lockfile version of {package}")
            else:
                source = paths[package.removesuffix(" (proc-macro)")]
            fallback = NPM_LICENSES.get(package) if product == "extension" else None
            for text in texts(source, missing_license=fallback):
                licenses[text].add(f"{product} / {package} ({expression})")
    if not licenses:
        raise ValueError("No third-party notices found")
    print("Vaulta experimental build — dependency notices")
    if platform == "macos":
        print("\nUniFFI source for the MPL components is available at")
        print("https://github.com/mozilla/uniffi-rs/tree/05b45b110f652d58d94c653992aeb3adc3a094f4")
        print((ROOT / "crates/vault-codes/NOTICE.md").read_text())
    for text, components in licenses.items():
        print("\n" + "=" * 72 + "\n" + "\n".join(sorted(components)) + "\n\n" + text)


if __name__ == "__main__":
    if len(sys.argv) != 2 or sys.argv[1] not in ("macos", "extension"):
        sys.exit("Usage: notices.py macos|extension")
    notices(sys.argv[1])
