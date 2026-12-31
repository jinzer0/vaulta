import sys
from hashlib import sha256
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch
import io
import json
import os
from contextlib import redirect_stdout

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
from notices import notices, texts
from licenses import ROOT, inventory


class NoticeTests(unittest.TestCase):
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
                for product in products:
                    self.assertTrue(packages[product], product)
                    for name, expression in packages[product]:
                        label = f"{product} / {name} ({expression})"
                        self.assertTrue(label in body, label)
                if "vault-ffi" in products:
                    for filename in ("NOTICE", "LICENSE-MIT"):
                        text = (ROOT / "vendor/openvireo-kdbx" / filename).read_text().strip()
                        self.assertTrue(text in body, filename)
                if "extension" in products:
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
