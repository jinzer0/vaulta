import base64
import hashlib
import json
import os
import pathlib
import platform
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]


class ReleaseTests(unittest.TestCase):
    def test_local_app_identity(self):
        with (ROOT / "packaging/Info.plist").open("rb") as f:
            info = plistlib.load(f)
        self.assertEqual(info["CFBundleExecutable"], "Vaulta")
        self.assertEqual(info["LSMinimumSystemVersion"], "14.0")
        self.assertEqual(info["CFBundlePackageType"], "APPL")
        self.assertFalse(info.get("NSAppTransportSecurity", {}).get("NSAllowsArbitraryLoads"))

    def test_log_scan_does_not_echo_the_canary(self):
        with tempfile.TemporaryDirectory() as folder:
            log = pathlib.Path(folder, "build.txt")
            for value, expected in [("all tests passed", 0), ("fixture-secret", 1)]:
                log.write_text(value)
                result = subprocess.run(["python3", "scripts/check-logs.py", log],
                                        cwd=ROOT, capture_output=True, text=True)
                self.assertEqual(result.returncode, expected)
                self.assertNotIn(value, result.stdout + result.stderr)

    def test_release_rejects_unsigned_local_build(self):
        with tempfile.TemporaryDirectory() as folder:
            bad = pathlib.Path(folder, "Vaulta.app")
            bad.mkdir()
            result = subprocess.run(["scripts/check-release.sh", bad, "ABCDEFGHIJ"],
                                    cwd=ROOT, capture_output=True)
            self.assertNotEqual(0, result.returncode)
            self.assertIn(b"bundle layout (exit 1)", result.stderr)

    def test_gatekeeper_only_disallows_other_device_modes(self):
        for mode in ("--stage", "--check-kit"):
            with self.subTest(mode=mode):
                result = subprocess.run(
                    ["scripts/test-device-offline.sh", "--gatekeeper-only", mode],
                    cwd=ROOT, capture_output=True, text=True,
                )
                self.assertEqual(2, result.returncode)
                self.assertIn(f"{mode}: not allowed with argument --gatekeeper-only", result.stderr)

    def test_offline_build_selector_requires_a_staging_mode_and_matching_pair(self):
        for args, message in (
            (["--build", "1"], "--build requires --stage or --gatekeeper-only"),
            (["--gatekeeper-only", "--build", "4"], "--build must belong to the selected pair"),
            (["--stage", "--pair", "8-9", "--build", "7"], "--build must belong to the selected pair"),
            (["--stage", "--pair", "9-10", "--build", "8"], "--build must belong to the selected pair"),
            (["--stage", "--pair", "10-11", "--build", "9"], "--build must belong to the selected pair"),
            (["--stage", "--pair", "11-12", "--build", "10"], "--build must belong to the selected pair"),
        ):
            with self.subTest(args=args):
                result = subprocess.run(["scripts/test-device-offline.sh", *args],
                                        cwd=ROOT, capture_output=True, text=True)
                self.assertEqual(2, result.returncode)
                self.assertIn(message, result.stderr)

    @unittest.skipUnless(sys.platform == "darwin" and platform.machine() == "arm64"
                         and int(platform.mac_ver()[0].split(".")[0]) >= 14,
                         "device kit preflight requires Apple Silicon macOS 14+")
    def test_build_12_kit_rejects_replacement_with_matching_manifest(self):
        runner = pathlib.Path("scripts/test-device-offline.sh")
        candidate = pathlib.Path("Vaulta-0.1.0-build12-arm64.zip")
        files = [
            candidate,  # Check the replacement before reaching the build 11 fixture.
            pathlib.Path("Vaulta-0.1.0-build11-arm64.zip"),
            pathlib.Path("scripts/check-release.sh"),
            pathlib.Path("scripts/test-signed-update.py"),
            pathlib.Path("scripts/install-update.py"),
        ]
        with tempfile.TemporaryDirectory() as directory:
            kit = pathlib.Path(directory)
            (kit / "scripts").mkdir()
            shutil.copy2(ROOT / runner, kit / runner)
            for path in files:
                (kit / path).write_bytes(b"synthetic kit file")
                (kit / path).chmod(0o700)
            (kit / "SHA256SUMS.txt").write_text("".join(
                f"{hashlib.sha256((kit / path).read_bytes()).hexdigest()}  {path}\n"
                for path in [*files, runner]
            ))
            result = subprocess.run(
                [str(kit / runner), "--check-kit", "--pair", "11-12"],
                cwd=kit, capture_output=True, text=True,
            )
        self.assertEqual(1, result.returncode, result.stderr)
        self.assertIn(f"Digest differs from recorded notarized ZIP: {candidate}", result.stderr)

    def test_matrix_covers_all_ids_once(self):
        plan = (ROOT / "docs/milestone-1.md").read_text()
        expected = []
        phase = None
        for line in plan.splitlines():
            if line.startswith("## "):
                section = re.match(r"## Phase ([0-4])\b", line)
                phase = section[1] if section else None
            if phase is not None:
                expected.extend((phase, code) for code in re.findall(r"\b[A-Z]\d{2}\b", line))
        evidence = (ROOT / "docs/validation.md").read_text()
        matches = re.findall(r"^\|\s*(\d+)\s*\|\s*([^|\s]+)\s*\|", evidence, re.MULTILINE)
        self.assertEqual([sum(row[0] == str(i) for row in expected) for i in range(5)],
                         [2, 19, 27, 20, 15])
        self.assertEqual(len(set(code for _, code in expected)), 83)
        self.assertCountEqual(matches, expected)


@unittest.skipUnless(os.environ.get("VAULTA_CHECK_BUNDLES") == "1",
                     "Run scripts/verify.sh to build and check the bundles.")
class BundleTests(unittest.TestCase):
    app = ROOT / "dist/Vaulta.app"
    candidate = ROOT / "dist/candidate/Vaulta.app"
    output = ROOT / "apps/extension/.output"

    def test_packaged_binaries_match_deployment_target(self):
        components = ("MacOS/Vaulta", "Helpers/native-host", "Helpers/vaulta")
        for bundle in (self.app, self.candidate):
            with (bundle / "Contents/Info.plist").open("rb") as stream:
                minimum = plistlib.load(stream)["LSMinimumSystemVersion"]
            self.assertEqual(minimum, "14.0", str(bundle))
            for component in components:
                with self.subTest(bundle=bundle, component=component):
                    binary = bundle / "Contents" / component
                    architecture = subprocess.check_output(["/usr/bin/lipo", "-archs", binary], text=True)
                    self.assertEqual(architecture.strip(), "arm64")
                    commands = subprocess.check_output(["/usr/bin/vtool", "-show-build", binary], text=True)
                    fields = dict(re.findall(r"(?m)^[ \t]*(platform|minos)[ \t]+(\S+)[ \t]*$", commands))
                    self.assertEqual(fields, {"platform": "MACOS", "minos": minimum})

    def test_kdbx_writers_match_reviewed_matrix(self):
        writers = {"openvireo", "keepass", "keepassxcr"}
        if os.environ.get("KEEPASSXC_CLI"):
            writers.add("KeePassXC")
        if os.environ.get("MACPASS_APP") or os.environ.get("MACPASS_PROBE"):
            writers.add("MacPassKit")

        def rows(path):
            return [line for line in path.read_text().splitlines()
                    if line.startswith(("| 3.", "| 4."))]

        expected = [row for row in rows(ROOT / "docs/compatibility.md")
                    if row.split("|")[3].strip() in writers]
        self.assertEqual(len(set(expected)), 12 * len(writers))
        self.assertEqual(rows(pathlib.Path(os.environ["VAULTA_CHECK_MATRIX"])), expected)

    def test_bundled_notices(self):
        for directory, package in [(self.app / "Contents/Resources", "openvireo-kdbx"),
                                   (self.output / "chrome-mv3", "react"),
                                   (self.output / "firefox-mv3", "react")]:
            with self.subTest(directory=directory):
                notices = (directory / "Third-Party-Notices.txt").read_text()
                self.assertIn(package, notices)
                self.assertIn("copyright", notices.lower())

    def test_local_signature_rejects_tampering_and_fails_release_gate(self):
        verify = ["codesign", "--verify", "--strict", "--deep"]
        subprocess.run([*verify, self.app], check=True)
        result = subprocess.run(["scripts/check-release.sh", self.app, "ABCDEFGHIJ"],
                                cwd=ROOT, capture_output=True)
        self.assertNotEqual(0, result.returncode)
        with tempfile.TemporaryDirectory() as directory:
            candidate = pathlib.Path(directory, "Vaulta.app")
            subprocess.run(["ditto", self.app, candidate], check=True)
            subprocess.run([*verify, candidate], check=True)
            with (candidate / "Contents/Helpers/native-host").open("ab") as helper:
                helper.write(b"modified")
            result = subprocess.run([*verify, candidate], capture_output=True)
            self.assertNotEqual(0, result.returncode)

    def test_firefox_manifest_discloses_native_data_transmission(self):
        manifest = json.loads((self.output / "firefox-mv3/manifest.json").read_text())
        consent = manifest["browser_specific_settings"]["gecko"]["data_collection_permissions"]
        self.assertEqual(
            consent,
            {"required": ["authenticationInfo", "browsingActivity", "personallyIdentifyingInfo"]},
        )

    def test_native_registration_matches_extensions_and_host(self):
        chrome = json.loads((self.output / "chrome-mv3/manifest.json").read_text())
        firefox = json.loads((self.output / "firefox-mv3/manifest.json").read_text())
        # Chromium maps each nibble of the first 128 digest bits to a-p.
        digest = hashlib.sha256(base64.b64decode(chrome["key"])).hexdigest()
        extension_id = "".join(chr(97 + int(n, 16)) for n in digest[:32])
        origin = f"chrome-extension://{extension_id}/"
        gecko = firefox["browser_specific_settings"]["gecko"]["id"]
        helper = self.app / "Contents/Helpers/native-host"
        with tempfile.TemporaryDirectory() as home:
            env = dict(os.environ, HOME=home, VAULTA_NATIVE_HOST=str(helper))
            for browser in ("chrome", "chromium", "edge", "brave", "vivaldi", "firefox"):
                with self.subTest(browser=browser):
                    tool = ["scripts/install-native.sh", browser]
                    options = ["--share-with-chrome"] if browser == "brave" else []
                    path = pathlib.Path(subprocess.check_output(
                        [*tool, "install", *options], text=True, cwd=ROOT, env=env).strip())
                    self.assertTrue(path.is_relative_to(home))
                    manifest = json.loads(path.read_text())
                    self.assertEqual(manifest["path"], str(helper))
                    if browser == "firefox":
                        self.assertEqual(manifest["allowed_extensions"], [gecko])
                        args = [path, gecko]
                    else:
                        self.assertEqual(manifest["allowed_origins"], [origin])
                        args = [origin]
                    # EOF at launch tests the packaged host's identity allowlist
                    # without attempting a connection to a running application.
                    subprocess.run([helper, *args], env=env, input=b"", check=True)
                    subprocess.check_output([*tool, "remove", *options], cwd=ROOT, env=env)
                    self.assertFalse(path.exists())
