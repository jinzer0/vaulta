import sys
from hashlib import sha256
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch
import io
import json
import os
import subprocess
from contextlib import redirect_stdout

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
from notices import notices, texts
from licenses import ROOT, inventory

PSL_DEPENDENCIES = (
    ("extension", "extension", "tldts", "7.6.10", "MIT",
     "https://github.com/publicsuffix/list/blob/12c041cdee5e0c1f58bbb79e9b5bb8866d556023/public_suffix_list.dat"),
    ("macos", "vault-ffi", "public-suffix", "v0.2.0", "MIT OR Apache-2.0",
     "https://github.com/1Password/passkey-rs/blob/d619c62515ed34a62152393e2d341023726b4433/public-suffix/public_suffix_list.dat"),
)


class NoticeTests(unittest.TestCase):
    def assert_psl_notice(self, body, platform):
        mpl = (ROOT / "packaging/licenses/05b45b110f652d58d94c653992aeb3adc3a094f4.txt").read_text().strip()
        sections = body.split("\n" + "=" * 72 + "\n")
        go_label = "vault-ffi / public-suffix v0.2.0 / Go publicsuffix code (BSD-3-Clause)"
        if platform == "macos":
            go_license = (ROOT / "packaging/licenses/golang-x-net-v0.59.0.txt").read_text().strip()
            self.assertTrue(any(go_label in section and go_license in section for section in sections))
        else:
            self.assertNotIn(go_label, body)
        for target, product, name, version, expression, url in PSL_DEPENDENCIES:
            if target != platform:
                self.assertNotIn(url, body)
                continue
            self.assertIn(f"{product} / {name} {version} ({expression})", body)
            label = f"{product} / {name} {version} / Public Suffix List (MPL-2.0)\nSource: {url}"
            self.assertIn(label, body)
            self.assertTrue(any(label in section and mpl in section for section in sections))

    def test_public_suffix_notices_and_unreviewed_versions(self):
        for platform, product, name, reviewed, expression, _ in PSL_DEPENDENCIES:
            for version in (reviewed, "99.0.0" if platform == "extension" else "v99.0.0"):
                with self.subTest(platform=platform, version=version), TemporaryDirectory() as directory:
                    root = Path(directory)
                    source = root / "apps/extension/node_modules" / name
                    source.mkdir(parents=True)
                    (source / "LICENSE").write_text("Dependency code license")
                    (source / "package.json").write_text(json.dumps({"version": version}))
                    notice = root / "crates/vault-codes/NOTICE.md"
                    notice.parent.mkdir(parents=True)
                    notice.write_text("Wordlist notice")
                    package = f"{name} {version}"
                    metadata = {"packages": [{"name": name, "version": version.removeprefix("v"),
                                              "source": "registry", "manifest_path": str(source / "Cargo.toml")}]}
                    with patch("notices.ROOT", root), patch("notices.inventory", return_value={
                        product: {(package, expression)},
                    }), patch("subprocess.check_output", return_value=json.dumps(metadata)), \
                            redirect_stdout(io.StringIO()) as output:
                        if version == reviewed:
                            notices(platform)
                            self.assert_psl_notice(output.getvalue(), platform)
                            self.assertIn("Dependency code license", output.getvalue())
                        else:
                            with self.assertRaisesRegex(ValueError, f"Public Suffix List.*{package}"):
                                notices(platform)
                            self.assertEqual(output.getvalue(), "")

    def assert_re2js_notices(self, body):
        license_text = (ROOT / "packaging/licenses/unicode-17.0.0.txt").read_text().strip()
        label = "extension / re2js 2.13.1 / Unicode Character Database 17.0.0 (Unicode-3.0)"
        source = "Source: https://www.unicode.org/Public/17.0.0/ucd/ReadMe.txt"
        self.assertIn(f"{label}\nCopyright © 2025 Unicode, Inc.\n{source}\n\n{license_text}", body)
        for component, filename in (
            ("Go regexp and regexp/syntax", "golang-go-regexp.txt"),
            ("Google RE2", "google-re2.txt"),
            ("Google RE2/J", "google-re2j.txt"),
        ):
            label = f"extension / re2js 2.13.1 / {component} (BSD-3-Clause)"
            license_text = (ROOT / "packaging/licenses" / filename).read_text().strip()
            sections = body.split("\n" + "=" * 72 + "\n")
            self.assertTrue(any(label in section and license_text in section for section in sections),
                            f"Missing {component} attribution or license")
        self.assertIn("Copyright 2010 Google Inc. All Rights Reserved.", body)

    def test_re2js_notices_and_unreviewed_versions(self):
        dependency = "re2js"
        for version in ("2.13.1", "99.0.0"):
            with self.subTest(version=version), TemporaryDirectory() as directory:
                root = Path(directory)
                source = root / "apps/extension/node_modules" / dependency
                source.mkdir(parents=True)
                (source / "LICENSE").write_text("RE2JS code license")
                (source / "package.json").write_text(json.dumps({"version": version}))
                with patch("notices.ROOT", root), patch("notices.inventory", return_value={
                    "extension": {(f"{dependency} {version}", "MIT")},
                }), redirect_stdout(io.StringIO()) as output:
                    if version == "2.13.1":
                        notices("extension")
                        self.assertIn("RE2JS code license", output.getvalue())
                        self.assert_re2js_notices(output.getvalue())
                    else:
                        with self.assertRaisesRegex(ValueError, "Review upstream notices for re2js"):
                            notices("extension")
                        self.assertEqual(output.getvalue(), "")

    def test_project_license_is_apache_2_0(self):
        self.assertEqual(
            sha256((ROOT / "LICENSE").read_bytes()).hexdigest(),
            "cfc7749b96f63bd31c3c42b5c471bf756814053e847c10f3eb003417bc523d30",
        )

    def test_bundled_build_helpers_are_in_extension_inventory(self):
        with patch("subprocess.check_output", return_value=""):
            packages = inventory()
        for package in (("rolldown 1.6.0", "MIT"), ("vite 8.4.6", "MIT")):
            with self.subTest(package=package[0]):
                self.assertIn(package, packages["extension"])
                self.assertNotIn(package, packages["extension-build"])

    @unittest.skipUnless(os.environ.get("VAULTA_CHECK_BUNDLES") == "1",
                         "Run scripts/verify.sh to build and check the bundles.")
    def test_bundles_cover_runtime_inventory(self):
        packages = inventory()
        for bundle, products in (
            ("dist/Vaulta.app/Contents/Resources", ("vault-ffi", "native-host", "vault-cli")),
            ("apps/extension/.output/chrome-mv3", ("extension",)),
            ("apps/extension/.output/firefox-mv3", ("extension",)),
        ):
            with self.subTest(bundle=bundle):
                self.assertEqual((ROOT / bundle / "LICENSE").read_bytes(),
                                 (ROOT / "LICENSE").read_bytes())
                body = (ROOT / bundle / "Third-Party-Notices.txt").read_text()
                self.assertFalse(str(ROOT) in body, "Build path in dependency notices")
                self.assert_psl_notice(body, "extension" if "extension" in products else "macos")
                for product in products:
                    self.assertTrue(packages[product], product)
                    for name, expression in packages[product]:
                        label = f"{product} / {name} ({expression})"
                        self.assertTrue(label in body, label)
                if "vault-ffi" in products:
                    compiler = os.environ.get("RUSTC", os.environ.get("CARGO_BUILD_RUSTC", "rustc"))
                    sysroot = Path(subprocess.check_output([compiler, "--print", "sysroot"], text=True).strip())
                    expected = sysroot / "share/doc/rust/COPYRIGHT-library.html"
                    self.assertEqual((ROOT / bundle / "Rust-Standard-Library-Copyright.html").read_bytes(),
                                     expected.read_bytes())
                    for filename in ("NOTICE", "LICENSE-MIT"):
                        text = (ROOT / "vendor/openvireo-kdbx" / filename).read_text().strip()
                        self.assertTrue(text in body, filename)
                if "extension" in products:
                    self.assert_re2js_notices(body)
                    modules = ROOT / "apps/extension/node_modules"
                    sources = {
                        "wxt": ROOT / "packaging/licenses/wxt-0.21.5.txt",
                        "@wxt-dev/browser": modules / "@wxt-dev/browser/LICENSE",
                    }
                    for name, license_file in sources.items():
                        package = json.loads((modules / name / "package.json").read_text())
                        self.assertIn(f"extension / {name} {package['version']} ({package['license']})",
                                      body)
                        self.assertIn(license_file.read_text().strip(), body)

    def test_vendored_dependency_identity_and_notice(self):
        path = ROOT / "vendor/openvireo-kdbx"
        product = ROOT / "crates/vault-ffi"
        manifest = {"name": "openvireo-kdbx", "version": "1.2.2", "source": None,
                    "manifest_path": str(path / "Cargo.toml")}
        def cargo(args, **kwargs):
            if args[1] == "metadata":
                return json.dumps({"packages": [manifest]})
            return (f"vault-ffi v0.1.0 ({product})|\n"
                    f"openvireo-kdbx v1.2.2 ({path})|MIT OR Apache-2.0\n")
        with patch("subprocess.check_output", side_effect=cargo), redirect_stdout(io.StringIO()) as output:
            self.assertEqual(inventory()["vault-ffi"], {("openvireo-kdbx v1.2.2", "MIT OR Apache-2.0")})
            notices("macos")
        self.assertNotIn(str(ROOT), output.getvalue())
        for filename in ("NOTICE", "LICENSE-MIT"):
            self.assertIn((path / filename).read_text().strip(), output.getvalue())

    def test_missing_notice_is_an_error(self):
        with TemporaryDirectory() as d:
            with self.assertRaises(ValueError):
                texts(Path(d))
            (Path(d) / "NOTICE").write_text("Attribution only")
            with self.assertRaises(ValueError):
                texts(Path(d))

    def test_vendored_proc_macro_paths_stay_private(self):
        path = ROOT / "vendor/fixture (local|copy)"
        tree = f"fixture v1.0.0 (proc-macro) ({path})|MIT (*)\n"
        with patch("subprocess.check_output", return_value=tree):
            self.assertEqual(inventory()["vault-ffi"], {("fixture v1.0.0 (proc-macro)", "MIT")})

    def test_preserve_all_license_and_notice_texts(self):
        with TemporaryDirectory() as d:
            source = Path(d)
            for name in ("LICENSE-APACHE", "LICENSE-MIT", "NOTICE", "secret"):
                (source / name).write_text(name)
            self.assertEqual(texts(source), ["LICENSE-APACHE", "LICENSE-MIT", "NOTICE"])
