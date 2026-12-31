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
MPL_LICENSE = LICENSES_PATH / "05b45b110f652d58d94c653992aeb3adc3a094f4.txt"
GO_PUBLIC_SUFFIX_LICENSE = LICENSES_PATH / "golang-x-net-v0.59.0.txt"
RE2JS_VERSION = "2.13.1"
RE2JS_NOTICES = (
    ("unicode-17.0.0.txt",
     "Unicode Character Database 17.0.0 (Unicode-3.0)\n"
     "Copyright © 2025 Unicode, Inc.\n"
     "Source: https://www.unicode.org/Public/17.0.0/ucd/ReadMe.txt"),
    ("golang-go-regexp.txt",
     "Go regexp and regexp/syntax (BSD-3-Clause)\n"
     "License reference: https://github.com/golang/go/blob/go1.26.0/LICENSE"),
    ("google-re2.txt",
     "Google RE2 (BSD-3-Clause)\n"
     "License reference: https://github.com/google/re2/blob/2025-11-05/LICENSE"),
    ("google-re2j.txt",
     "Google RE2/J (BSD-3-Clause)\n"
     "Copyright 2010 Google Inc. All Rights Reserved.\n"
     "License reference: https://github.com/google/re2j/blob/01378774044eab13cae28a1f38075b0161f65670/LICENSE"),
)
PSL_SOURCES = {
    # tldts commit 2dba77d4f3e4c6bfd2cba221c824248e19f1ec60, trie blob
    # 7f309562ce0fd10a514b949a5fd7f6d52fe8bda4, and its publicsuffix/list gitlink.
    ("extension", "tldts"): (
        "7.6.10",
        "https://github.com/publicsuffix/list/blob/12c041cdee5e0c1f58bbb79e9b5bb8866d556023/public_suffix_list.dat",
    ),
    ("macos", "public-suffix"): (
        "v0.2.0",
        "https://github.com/1Password/passkey-rs/blob/d619c62515ed34a62152393e2d341023726b4433/public-suffix/public_suffix_list.dat",
    ),
}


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
    for product, packages in sorted(inventory(platform).items()):
        if product == "extension-build" or (product == "extension") != (platform == "extension"):
            continue
        for package, expression in sorted(packages):
            if expression not in REVIEWED:
                raise ValueError(f"Unreviewed license expression in {package}")
            dependency = package.removesuffix(" (proc-macro)")
            name, version = dependency.rsplit(" ", 1)
            reviewed_version, psl_url = PSL_SOURCES.get((platform, name), (None, None))
            if reviewed_version is not None and version != reviewed_version:
                raise ValueError(f"Review Public Suffix List provenance for {package}")
            if product == "extension":
                source = ROOT / "apps/extension/node_modules" / name
                if json.loads((source / "package.json").read_text())["version"] != version:
                    raise ValueError(f"Install lockfile version of {package}")
            else:
                source = paths[dependency]
            fallback = NPM_LICENSES.get(package) if product == "extension" else None
            for text in texts(source, missing_license=fallback):
                licenses[text].add(f"{product} / {package} ({expression})")
            if platform == "extension" and name == "re2js":
                if version != RE2JS_VERSION:
                    raise ValueError(f"Review upstream notices for {package}")
                for filename, attribution in RE2JS_NOTICES:
                    license_text = (LICENSES_PATH / filename).read_text(encoding="utf-8").strip()
                    if not license_text:
                        raise ValueError(f"Missing license text for {filename}")
                    licenses[license_text].add(f"{product} / {package} / {attribution}")
            if psl_url is not None:
                mpl = MPL_LICENSE.read_text(encoding="utf-8").strip()
                licenses[mpl].add(f"{product} / {package} / Public Suffix List (MPL-2.0)\nSource: {psl_url}")
            if platform == "macos" and name == "public-suffix":
                go_license = GO_PUBLIC_SUFFIX_LICENSE.read_text(encoding="utf-8").strip()
                licenses[go_license].add(
                    f"{product} / {package} / Go publicsuffix code (BSD-3-Clause)\n"
                    "Copyright 2012 The Go Authors.\n"
                    "Source: https://github.com/golang/net/tree/v0.59.0/publicsuffix"
                )
    if not licenses:
        raise ValueError("No third-party notices found")
    print("Vaulta experimental build — dependency notices")
    if platform == "macos":
        print("\nSource for the UniFFI MPL components is available at")
        print("https://github.com/mozilla/uniffi-rs/tree/05b45b110f652d58d94c653992aeb3adc3a094f4")
        print((ROOT / "crates/vault-codes/NOTICE.md").read_text())
    for text, components in licenses.items():
        print("\n" + "=" * 72 + "\n" + "\n".join(sorted(components)) + "\n\n" + text)


if __name__ == "__main__":
    if len(sys.argv) != 2 or sys.argv[1] not in ("macos", "extension"):
        sys.exit("Usage: notices.py macos|extension")
    notices(sys.argv[1])
