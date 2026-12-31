"""Exercise connector recovery without browsing or touching the user's home."""
import json
import os
from pathlib import Path
import socket
import subprocess
import tempfile
import threading
import unittest

ROOT = Path(__file__).resolve().parents[1]
NATIVE = ROOT / "scripts/install-native.sh"
SSH = ROOT / "crates/ssh-agent/bin/vaulta-ssh-env"
NAME = "local.vaulta.connector.json"


class Connectors(unittest.TestCase):
    def setUp(self):
        # Keep the path short enough for Darwin's Unix domain socket limit.
        tmp = tempfile.TemporaryDirectory(dir="/tmp")
        self.addCleanup(tmp.cleanup)
        self.home = Path(tmp.name)
        self.helper = self.home / "native host"
        self.helper.write_text("#!/bin/sh\nexit 0\n")
        self.helper.chmod(0o700)
        self.env = dict(HOME=tmp.name, PATH=os.environ["PATH"],
                        VAULTA_NATIVE_HOST=str(self.helper),
                        SSH_AUTH_SOCK=str(self.home / "previous.sock"))
        self.support = self.home / "Library/Application Support"
        self.vivaldi = self.support / "Vivaldi/NativeMessagingHosts"
        self.chrome = self.support / "Google/Chrome/NativeMessagingHosts"

    def native(self, action, success=True, browser="vivaldi", shared=False):
        options = ["--share-with-chrome"] if shared else []
        result = subprocess.run([NATIVE, browser, action, *options], env=self.env,
                                text=True, capture_output=True, timeout=10)
        self.assertEqual(result.returncode == 0, success, result)
        self.assertNotIn("Traceback", result.stderr)
        return result

    def brave(self, action, success=True):
        return self.native(action, success, "brave", shared=True)

    def test_brave_requires_explicit_sharing(self):
        for action in ("install", "status"):
            result = self.native(action, False, "brave")
            self.assertIn("--share-with-chrome", result.stderr)
        self.native("install", False, "chrome", shared=True)
        self.brave("status", False)
        self.assertFalse(self.support.exists())
        path = Path(self.brave("install").stdout.strip())
        self.assertEqual(path, self.chrome / NAME)
        self.assertEqual(json.loads(path.read_bytes())["allowed_origins"],
                         ["chrome-extension://nogghgfkkepcmjpkgckkhjnofnnknmpg/"])
        self.assertIn("Managed by brave", self.brave("status").stdout)
        self.assertIn("Managed by brave", self.native("status", browser="chrome").stdout)
        self.native("install", False, "chrome")
        self.native("remove", False, "chrome")
        self.native("remove", browser="brave")
        self.assertTrue(path.exists())
        self.brave("remove")
        self.brave("remove")
        self.assertFalse(path.exists())
        self.brave("status", False)

    def test_brave_reuses_existing_chrome_registration_without_ownership(self):
        path = Path(self.native("install", browser="chrome").stdout.strip())
        original = path.stat().st_ino, path.read_bytes()
        self.brave("install")
        self.assertIn("Managed by chrome", self.brave("status").stdout)
        self.assertIn("preserved", self.brave("remove").stdout)
        self.assertEqual(original, (path.stat().st_ino, path.read_bytes()))
        self.native("status", browser="chrome")
        self.native("remove", browser="chrome")

    def test_brave_rejects_unknown_chrome_configuration(self):
        path = Path(self.native("install", browser="chrome").stdout.strip())
        changed = json.loads(path.read_bytes())
        changed["allowed_origins"].append("chrome-extension://" + "a" * 32 + "/")
        for body in (b"other", json.dumps(changed, indent=2).encode()):
            path.write_bytes(body)
            for action in ("install", "status", "remove"):
                self.brave(action, False)
                self.assertEqual(path.read_bytes(), body)

    def test_brave_legacy_cleanup_only(self):
        path = Path(self.native("install", browser="chrome").stdout.strip())
        legacy = self.support / "BraveSoftware/Brave-Browser/NativeMessagingHosts" / NAME
        legacy.parent.mkdir(parents=True)
        legacy.write_bytes(path.read_bytes())
        self.native("remove", browser="brave")
        self.assertFalse(legacy.exists())
        self.assertTrue(path.exists())

    def test_status_remove_and_missing_host(self):
        self.chrome.mkdir(parents=True)
        other = self.chrome / NAME
        other.write_bytes(b"existing Chrome configuration")
        self.native("status", False)
        path = Path(self.native("install").stdout.strip())
        self.assertEqual(path, self.vivaldi / NAME)
        self.assertEqual(json.loads(path.read_bytes())["path"], str(self.helper.resolve()))
        original = path.stat().st_ino
        self.native("install")
        self.assertEqual(original, path.stat().st_ino)
        self.native("status")
        self.helper.unlink()
        self.native("status", False)
        self.native("install", False)
        self.native("remove")
        self.native("remove")
        self.assertFalse(path.exists())
        self.assertEqual(other.read_bytes(), b"existing Chrome configuration")

    def test_existing_config_preserved(self):
        self.vivaldi.mkdir(parents=True)
        path = self.vivaldi / NAME
        for body in [b'{"path":"other"}', b'{invalid', b'\xff']:
            path.write_bytes(body)
            for action in ["status", "install", "remove"]:
                self.native(action, False)
                self.assertEqual(path.read_bytes(), body)
        path.unlink()
        path.symlink_to(self.helper)
        for action in ["status", "install", "remove"]:
            self.native(action, False)
            self.assertTrue(path.is_symlink())

    def test_redirect_to_another_browser(self):
        self.chrome.mkdir(parents=True)
        self.vivaldi.parent.mkdir(parents=True)
        self.vivaldi.symlink_to(self.chrome)
        self.native("install", False)
        self.assertFalse((self.chrome / NAME).exists())

    def test_missing_symlink_target_allows_removal(self):
        target = self.helper.rename(self.home / "target")
        self.helper.symlink_to(target.name)
        path = Path(self.native("install").stdout.strip())
        self.assertEqual(json.loads(path.read_bytes())["path"], str(target.resolve()))
        target.unlink()
        for action in ("install", "status"):
            self.assertIn("Native host unavailable", self.native(action, False).stderr)
        self.native("remove")
        self.assertFalse(path.exists())

    def test_unresolvable_helper_preserves_configuration(self):
        self.check_helper_cycle()

    def test_helper_cycle_with_permissive_resolve(self):
        # Simulate Python 3.13's non-strict resolve on older interpreters.
        self.env["PYTHONPATH"] = str(self.home)
        (self.home / "sitecustomize.py").write_text("""
import os
from pathlib import Path
resolve = Path.resolve
def permissive(path, strict=False):
    if strict:
        return resolve(path, strict=True)
    return Path(os.path.realpath(path))
Path.resolve = permissive
""")
        self.check_helper_cycle()

    def check_helper_cycle(self):
        path = Path(self.native("install").stdout.strip())
        original = path.read_bytes()
        self.helper.unlink()
        self.helper.symlink_to(self.helper)
        for action in ("install", "status", "remove"):
            with self.subTest(action=action):
                result = self.native(action, False)
                self.assertEqual(path.read_bytes(), original)
                self.assertIn("Cannot resolve the native host path", result.stderr)

    def test_missing_directory_during_install_never_publishes_in_parent(self):
        self.env["PYTHONPATH"] = str(self.home)
        (self.home / "sitecustomize.py").write_text("""
import os
opener = os.open
def open_directory(path, *args, **kwargs):
    if path == "NativeMessagingHosts":
        os.rmdir(path)
    return opener(path, *args, **kwargs)
os.open = open_directory
""")
        self.native("install", False)
        self.assertEqual(list(self.support.rglob(NAME)), [])

    def test_failed_or_cancelled_publication(self):
        self.vivaldi.mkdir(parents=True)
        unrelated = self.vivaldi / "other.json"
        unrelated.write_bytes(b"prior")
        # Inject failures around the atomic publication in the child only.
        self.env["PYTHONPATH"] = str(self.home)
        (self.home / "sitecustomize.py").write_text("""
import os, signal
from pathlib import Path
link = os.link
def publish(src, dst):
    mode = os.environ["FAILURE"]
    if mode == "race":
        Path(dst).write_bytes(b"concurrent")
    link(src, dst)
    if mode == "cancel":
        os.kill(os.getpid(), signal.SIGTERM)
    if mode in ("replace", "edit"):
        if mode == "replace":
            os.unlink(dst)
        Path(dst).write_bytes(b"concurrent")
    raise OSError("simulated failure")
os.link = publish
""")
        for mode in ("cancel", "error", "race", "replace", "edit"):
            with self.subTest(mode=mode):
                self.env["FAILURE"] = mode
                self.native("install", False)
                if mode in ("race", "replace", "edit"):
                    self.assertEqual((self.vivaldi / NAME).read_bytes(), b"concurrent")
                    (self.vivaldi / NAME).unlink()
                self.assertEqual(list(self.vivaldi.iterdir()), [unrelated])
                self.assertEqual(unrelated.read_bytes(), b"prior")
                self.env.pop("PYTHONPATH")
                self.native("install")
                self.native("remove")
                self.env["PYTHONPATH"] = str(self.home)

    def test_stalled_ssh_agent_does_not_run_child(self):
        runtime = self.home / ".vaulta"
        runtime.mkdir(mode=0o700)
        child = self.home / "ran"
        with socket.socket(socket.AF_UNIX) as listener:
            path = runtime / "agent.sock"
            listener.bind(str(path))
            path.chmod(0o600)
            listener.listen()
            # Leave the request unanswered. The connector must stop its probe.
            result = subprocess.run([SSH, "--", "touch", child], env=self.env,
                                    capture_output=True, timeout=6)
            self.assertEqual(result.returncode, 2)
            self.assertFalse(child.exists())

    def test_redirected_ssh_socket_is_not_contacted(self):
        runtime = self.home / ".vaulta"
        runtime.mkdir(mode=0o700)
        with socket.socket(socket.AF_UNIX) as listener:
            other = self.home / "previous.sock"
            listener.bind(str(other))
            other.chmod(0o600)
            listener.listen()
            listener.setblocking(False)
            (runtime / "agent.sock").symlink_to(other)
            probe = subprocess.run([SSH, "--status"], env=self.env,
                                   capture_output=True, timeout=6)
            self.assertEqual(probe.returncode, 2)
            with self.assertRaises(BlockingIOError):
                listener.accept()

    def test_disconnected_ssh_agent_does_not_run_child(self):
        runtime = self.home / "runtime"
        runtime.mkdir(mode=0o700)
        self.env["VAULTA_RUNTIME_DIR"] = str(runtime)
        child = self.home / "ran"
        with socket.socket(socket.AF_UNIX) as listener:
            listener.bind(str(runtime / "agent.sock"))
            (runtime / "agent.sock").chmod(0o600)
            listener.listen()
            listener.settimeout(5)

            def disconnect():
                with listener.accept()[0] as conn:
                    conn.recv(5)

            thread = threading.Thread(target=disconnect, daemon=True)
            thread.start()
            result = subprocess.run([SSH, "--", "touch", child], env=self.env,
                                    capture_output=True, timeout=10)
            thread.join(6)
            self.assertFalse(child.exists())
            self.assertEqual(result.returncode, 2)
