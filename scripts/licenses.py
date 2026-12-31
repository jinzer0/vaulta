"""Create per-artifact dependency inventories from the resolved local build."""
from collections import defaultdict
import json
from pathlib import Path
import subprocess
import sys

# Review new expressions before allowing them into an experimental artifact.
REVIEWED = {
    "MIT", "ISC", "0BSD", "BSD-2-Clause", "BSD-3-Clause", "Zlib", "MPL-2.0", "Apache-2.0",
    "Unicode-3.0", "Apache-2.0 OR MIT", "MIT OR Apache-2.0", "MIT/Apache-2.0",
    "Unlicense OR MIT", "Apache-2.0 AND ISC", "0BSD OR MIT OR Apache-2.0",
    "CC0-1.0 OR MIT-0 OR Apache-2.0", "MIT OR Zlib OR Apache-2.0",
    "Apache-2.0 WITH LLVM-exception OR Apache-2.0 OR MIT",
    "BSD-2-Clause OR Apache-2.0 OR MIT", "Zlib OR Apache-2.0 OR MIT",
    "(MIT OR Apache-2.0) AND Unicode-3.0",
}
ROOT = Path(__file__).resolve().parents[1]
# Chrome and Firefox bundle WXT runtime helpers, Rolldown's __commonJSMin,
# and the module-preload polyfill delegated by Vite.
EXTENSION_RUNTIME_FROM_BUILD = {"wxt", "@wxt-dev/browser", "rolldown", "vite"}


def cargo_inventory(result):
    for product in ("vault-ffi", "native-host", "vault-cli"):
        tree = subprocess.check_output(
            ["cargo", "tree", "--locked", "--target", "aarch64-apple-darwin",
             "-p", product, "--edges", "normal", "--prefix", "none", "--format", "{p}|{l}"],
            text=True, cwd=ROOT)
        for line in tree.splitlines():
            name, separator, license_id = line.removesuffix(" (*)").rpartition("|")
            if not separator:
                raise ValueError("Malformed Cargo dependency record")
            # Cargo includes absolute paths for both workspace and vendored crates.
            # Do not leak developer paths or omit vendored third-party licenses.
            label, marker, location = name.partition(" (/")
            if marker:
                folder = Path("/" + location.removesuffix(")")).resolve()
                if folder.is_relative_to(ROOT / "crates"):
                    continue
                if not folder.is_relative_to(ROOT / "vendor"):
                    raise ValueError(f"Unexpected dependency path for {label}")
                name = label
            result[product].add((name, license_id))


def inventory(platform=None):
    """Return the inventory for one platform or all artifacts by default."""
    if platform not in (None, "macos", "extension"):
        raise ValueError("Unknown dependency inventory platform")
    result = defaultdict(set)
    if platform != "extension":
        cargo_inventory(result)
    if platform == "macos":
        return result
    lock = json.loads((ROOT / "apps/extension/package-lock.json").read_text())
    for path, pkg in lock["packages"].items():
        if not path:
            continue
        name = path.split("node_modules/")[-1]
        build_only = pkg.get("dev") and name not in EXTENSION_RUNTIME_FROM_BUILD
        category = "extension-build" if build_only else "extension"
        result[category].add((name + " " + pkg["version"], pkg.get("license", "UNKNOWN")))
    return result


if __name__ == "__main__":
    errors = set()
    print("# Dependency inventory\n\nGenerated with `python3 scripts/licenses.py`. "
          "Includes transitive dependencies. Review notices separately before release.\n")
    for product, rows in sorted(inventory().items()):
        print(f"## {product} ({len(rows)})\n\n| Package | License |\n|---|---|")
        for package, license_id in sorted(rows):
            print(f"| {package} | {license_id} |")
            if license_id not in REVIEWED:
                errors.add(package)
        print()
    if errors:
        sys.exit("Review these packages: " + ", ".join(sorted(errors)))
