"""Exercise staging in a temporary tree without building or contacting signing services."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
RUST_NOTICE = "Contents/Resources/Rust-Standard-Library-Copyright.html"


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
        self.rust_notice = self.install_rustc(self.root, b"<html>Default Rust notice</html>\n")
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
        shift 5
        if [[ "$#" == 1 && "$1" == --show-bin-path ]]; then
            echo "bin/$profile"
            exit 0
        fi
        [[ "$#" == 6 && "$1" == --product && "$2" == Vaulta &&
           "$3" == -Xlinker && "$4" == -map && "$5" == -Xlinker ]]
        link_map=$6
        [[ -L "$VAULTA_RUST_ARCHIVE" &&
           "$VAULTA_RUST_ARCHIVE" -ef "$PWD/target/$profile/libvault_ffi.a" ]]
        linked_archive=${SWIFT_LINKED_ARCHIVE:-$VAULTA_RUST_ARCHIVE}
        mkdir -p "bin/$profile"
        cp "$linked_archive" "bin/$profile/Vaulta"
        printf '# Path: %s\\n# Object files:\\n[  1] %s(vault_ffi.o)\\n' \\
            "$PWD/bin/$profile/Vaulta" "$linked_archive" > "$link_map" ;;
    codesign:--force)
        if [[ "${!#}" == *.app ]]; then
            test -s "${!#}/Contents/Resources/Rust-Standard-Library-Copyright.html"
        fi ;;
    codesign:--verify) exit "${VERIFY_EXIT:-0}" ;;
esac
""")
            stub.chmod(0o755)

    def install_rustc(self, directory, notice):
        notice_path = directory / "test sysroot/share/doc/rust/COPYRIGHT-library.html"
        notice_path.parent.mkdir(parents=True)
        notice_path.write_bytes(notice)
        compiler = directory / "rustc"
        compiler.write_text("""#!/bin/bash
set -eu
test "$*" = "--print sysroot"
printf '%s\\n' "$(dirname "$0")/test sysroot"
""")
        compiler.chmod(0o755)
        return notice_path

    def build(self, *args, verify=0, **overrides):
        env = dict(os.environ, PATH=f"{self.root}:{os.environ['PATH']}", VERIFY_EXIT=str(verify))
        for variable in ("RUSTC", "CARGO_BUILD_RUSTC", "SWIFT_LINKED_ARCHIVE"):
            env.pop(variable, None)
        env.update(overrides)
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
            self.assertEqual((self.root / path / RUST_NOTICE).read_bytes(),
                             self.rust_notice.read_bytes())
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

    def test_link_map_naming_wrong_archive_keeps_existing_app(self):
        result = self.build("--candidate")
        self.assertEqual(result.returncode, 0, result.stderr)
        candidate = self.root / "dist/candidate"
        previous = candidate / "Vaulta.app/Contents/MacOS/Vaulta"
        previous.write_text("previous")
        wrong_archive = self.root / "target/debug/libvault_ffi.a"
        wrong_archive.parent.mkdir()
        wrong_archive.write_text("debug\n")
        calls = self.root / "calls"
        calls.unlink()

        failure = self.build("--candidate", SWIFT_LINKED_ARCHIVE=str(wrong_archive))

        self.assertEqual(failure.returncode, 1, failure.stderr)
        self.assertIn("Vaulta did not link the selected Rust archive.", failure.stderr)
        self.assertTrue(failure.stderr.endswith("Vaulta app stage: Swift application\n"))
        self.assertNotIn("codesign ", calls.read_text())
        self.assertEqual(previous.read_text(), "previous")
        self.assertEqual(list(candidate.glob(".build.*")), [])

    def test_cargo_compiler_overrides_select_the_matching_notice(self):
        build_compiler = self.root / "Cargo build compiler"
        rustc_override = self.root / "RUSTC compiler"
        build_notice = self.install_rustc(build_compiler, b"Cargo build compiler notice")
        rustc_notice = self.install_rustc(rustc_override, b"RUSTC compiler notice")
        overrides = {"CARGO_BUILD_RUSTC": str(build_compiler / "rustc")}
        bundled_notice = self.root / "dist/Vaulta.app" / RUST_NOTICE

        result = self.build(**overrides)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(bundled_notice.read_bytes(), build_notice.read_bytes())

        result = self.build(**overrides, RUSTC=str(rustc_override / "rustc"))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(bundled_notice.read_bytes(), rustc_notice.read_bytes())

    def test_missing_rust_notice_stops_before_signing(self):
        previous = self.root / "dist/candidate/Vaulta.app/Contents/MacOS/Vaulta"
        previous.parent.mkdir(parents=True)
        previous.write_text("previous")
        override = self.root / "RUSTC compiler"
        missing_notice = self.install_rustc(override, b"RUSTC compiler notice")
        missing_notice.unlink()

        result = self.build("--candidate", RUSTC=str(override / "rustc"))

        self.assertNotEqual(result.returncode, 0)
        self.assertIn(str(missing_notice), result.stderr)
        calls = self.root / "calls"
        if calls.exists():
            self.assertNotIn("codesign ", calls.read_text())
        self.assertEqual(previous.read_text(), "previous")

    def test_unrecognized_arguments_stop_before_build(self):
        for args in [("--release",), ("--candidate", "extra")]:
            self.assertNotEqual(self.build(*args).returncode, 0)
        self.assertFalse((self.root / "calls").exists())

    def test_signing_failure_reports_stage_and_keeps_existing_app(self):
        self.assertEqual(self.build().returncode, 0)
        previous = self.root / "dist/Vaulta.app/Contents/MacOS/Vaulta"
        previous.write_text("previous")
        failure = self.build(verify=29)
        self.assertEqual(failure.returncode, 29)
        self.assertTrue(failure.stderr.endswith("Vaulta app stage: Signature verification\n"))
        self.assertEqual(previous.read_text(), "previous")
        self.assertEqual(list((self.root / "dist").glob(".build.*")), [])

    def test_failed_publish_and_failed_restore_keep_previous_bundle_in_staging(self):
        self.assertEqual(self.build().returncode, 0)
        previous = self.root / "dist/Vaulta.app/Contents/MacOS/Vaulta"
        previous.write_text("previous")
        move = self.root / "mv"
        move.write_text('''#!/bin/bash
if [[ "$1" == "$PWD"/dist/.build.*/*.app && "$2" == dist/Vaulta.app ]]; then exit 31; fi
exec /bin/mv "$@"
''')
        move.chmod(0o755)
        failed = self.build()
        self.assertNotEqual(failed.returncode, 0)
        self.assertTrue(failed.stderr.endswith("Vaulta app stage: Bundle publication\n"))
        snapshots = list((self.root / "dist").glob(".build.*/previous.app/Contents/MacOS/Vaulta"))
        self.assertEqual([item.read_text() for item in snapshots], ["previous"])

    def test_cleanup_failure_retains_failed_exit_status_and_stage(self):
        remove = self.root / "rm"
        remove.write_text('''#!/bin/bash
if [[ "${!#}" == "$PWD"/dist/.build.* ]]; then exit 47; fi
exec /bin/rm "$@"
''')
        remove.chmod(0o755)
        failed = self.build()
        self.assertEqual(failed.returncode, 47)
        self.assertTrue(failed.stderr.endswith("Vaulta app stage: Staging cleanup\n"))

    def test_terminated_publication_restores_previous_app(self):
        self.assertEqual(self.build().returncode, 0)
        previous = self.root / "dist/Vaulta.app/Contents/MacOS/Vaulta"
        previous.write_text("previous")
        move = self.root / "mv"
        move.write_text('''#!/bin/bash
if [[ "$1" == "$PWD"/dist/.build.*/Vaulta.app && "$2" == dist/Vaulta.app ]]; then
    kill -TERM "$PPID"
    exit 0
fi
exec /bin/mv "$@"
''')
        move.chmod(0o755)
        failed = self.build()
        self.assertEqual(failed.returncode, 143)
        self.assertTrue(failed.stderr.endswith("Vaulta app stage: Bundle publication\n"))
        self.assertEqual(previous.read_text(), "previous")
        self.assertEqual(list((self.root / "dist").glob(".build.*")), [])
