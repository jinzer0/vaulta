"""Exercise staging in a temporary tree without building or contacting signing services."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]


class BuildAppTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        for file in ("LICENSE", "scripts/build-app.sh", "scripts/build-bridge.sh",
                     "packaging/Info.plist", "crates/vault-codes/NOTICE.md"):
            dest = self.root / file
            dest.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy(ROOT / file, dest)
        (self.root / "scripts/notices.py").write_text('print("notices")')
        for tool in ("cargo", "swift", "codesign"):
            stub = self.root / tool
            stub.write_text("""#!/bin/bash
set -eu
echo "$(basename "$0") $*" >> calls
profile=debug
case " $* " in *" --release "*|*" --profile release "*|*" -c release "*) profile=release;; esac
case "$(basename "$0"):$1" in
    cargo:build)
        mkdir -p "target/$profile"
        case " $* " in
            *" -p vault-ffi "*) files=libvault_ffi.a ;;
            *" -p vault-cli -p native-host "*) files="native-host vaulta" ;;
            *) exit 2 ;;
        esac
        for file in $files; do
            echo "$profile" > "target/$profile/$file"
        done ;;
    cargo:run)
        while [[ "$1" != --out-dir ]]; do shift; done
        touch "$2"/{vault_ffi.swift,vault_ffiFFI.h,vault_ffiFFI.modulemap} ;;
    swift:build)
        mkdir -p "bin/$profile"
        echo "$profile" > "bin/$profile/Vaulta"
        echo "bin/$profile" ;;
    codesign:--verify) exit "${VERIFY_EXIT:-0}" ;;
esac
""")
            stub.chmod(0o755)

    def build(self, *args, verify=0):
        env = dict(os.environ, PATH=f"{self.root}:{os.environ['PATH']}", VERIFY_EXIT=str(verify))
        return subprocess.run(["scripts/build-app.sh", *args], cwd=self.root,
                              capture_output=True, text=True, env=env)

    def test_candidate_and_developer_builds_are_independent(self):
        for args, path, profile in [((), "dist/Vaulta.app", "debug"),
                                    (("--candidate",), "dist/candidate/Vaulta.app", "release")]:
            result = self.build(*args)
            self.assertEqual(result.returncode, 0, result.stderr)
            for binary in ("MacOS/Vaulta", "Helpers/vaulta", "Helpers/native-host"):
                self.assertEqual((self.root / path / "Contents" / binary).read_text().strip(), profile)
            self.assertEqual((self.root / path / "Contents/Resources/LICENSE").read_bytes(),
                             (ROOT / "LICENSE").read_bytes())
        self.assertIn("ad-hoc", result.stdout)
        calls = (self.root / "calls").read_text().splitlines()
        for profile in ("debug", "release"):
            self.assertTrue(any(f"--library target/{profile}/libvault_ffi.a" in c for c in calls))
        self.assertEqual(sum(c.startswith("codesign --force --sign - ") for c in calls), 6)
        paths = [self.root / folder / "Vaulta.app/Contents/MacOS/Vaulta"
                 for folder in ("dist", "dist/candidate")]
        for path in paths:
            path.write_text("previous")
        self.assertNotEqual(self.build("--candidate", verify=1).returncode, 0)
        for path in paths:
            self.assertEqual(path.read_text(), "previous")

    def test_unrecognized_arguments_stop_before_build(self):
        for args in [("--release",), ("--candidate", "extra")]:
            self.assertNotEqual(self.build(*args).returncode, 0)
        self.assertFalse((self.root / "calls").exists())
