"""Verify approval revocation across the browser host, CLI and stock OpenSSH."""
import argparse
import errno
import json
from pathlib import Path
import selectors
import socket
import struct
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
BROWSER_ORIGIN = "chrome-extension://nogghgfkkepcmjpkgckkhjnofnnknmpg/"
USERNAME = "synthetic-user"


def require_ip_denial():
    # Both TCP listeners are disposable and reachable only through loopback.
    for family, loopback in ((socket.AF_INET, "127.0.0.1"), (socket.AF_INET6, "::1")):
        with socket.socket(family) as listener, socket.socket(family) as client:
            listener.bind((loopback, 0))
            listener.listen(1)
            client.settimeout(2)
            try:
                client.connect(listener.getsockname())
            except OSError as error:
                if error.errno not in (errno.EACCES, errno.EPERM):
                    raise RuntimeError(f"{family.name} probe did not verify sandbox denial") from error
            else:
                raise RuntimeError(f"{family.name} connectivity is available during the offline test")
    print("PASS IPv4 and IPv6 TCP connects denied; testing private Unix IPC", flush=True)


def exercise(app, root, fixture):
    tools = app / "Contents/Helpers"
    runtime = root / "ipc"
    env = {
        "HOME": str(root), "CFFIXED_USER_HOME": str(root), "TMPDIR": str(root),
        "VAULTA_RUNTIME_DIR": str(runtime), "SSH_AUTH_SOCK": str(runtime / "agent.sock"),
        "PATH": "/usr/bin:/bin", "LC_ALL": "C",
    }
    clients = []
    with subprocess.Popen([fixture], env=env, cwd=root, stdin=subprocess.PIPE,
                          stdout=subprocess.PIPE) as service:

        def launch(args):
            process = subprocess.Popen(args, env=env, cwd=root, stdin=subprocess.PIPE,
                                       stdout=subprocess.PIPE, stderr=subprocess.PIPE)
            clients.append(process)
            return process

        def read_reply():
            with selectors.DefaultSelector() as selector:
                selector.register(service.stdout, selectors.EVENT_READ)
                assert selector.select(8), "Test service timed out"
            reply = service.stdout.readline().decode().split()
            assert reply, f"Test service exited {service.poll()}"
            return reply

        def command(text):
            service.stdin.write((text + "\n").encode())
            service.stdin.flush()
            return read_reply()

        def session(reply):
            assert len(reply) == 3 and reply[0] == "HANDLE", "Expected a synthetic vault session"
            return reply[1:]

        def browser(request):
            body = json.dumps(request).encode()
            process = launch([tools / "native-host", BROWSER_ORIGIN])
            process.stdin.write(struct.pack("=I", len(body)) + body)
            process.stdin.close()
            process.stdin = None
            return process

        def browser_reply(process):
            data, error = process.communicate(timeout=8)
            assert process.returncode == 0 and not error and len(data) >= 4
            assert struct.unpack("=I", data[:4])[0] == len(data) - 4
            return json.loads(data[4:])

        def allow(process, label):
            assert command("allow " + label) == ["ALLOWED"]
            output, _ = process.communicate(timeout=8)
            assert process.returncode == 0, (label, process.returncode)
            return output

        def pair():
            process = browser({"op": "pair"})
            assert command("allow Pair browser extension") == ["ALLOWED"]
            response = browser_reply(process)
            assert response["ok"] is True
            return response["token"]

        def login_field(vault, item):
            return launch([tools / "vaulta", "--vault", vault, "get", item])

        try:
            _, item = session(read_reply())
            fill = {"op": "fill", "token": pair(), "url": "https://example.invalid",
                    "id": item, "fields": ["username"]}

            pending = browser(fill)
            assert command("allow Browser fill") == ["ALLOWED"]
            assert browser_reply(pending) == {"ok": True, "fields": {"username": USERNAME}}

            pending = browser(fill)
            vault, _ = session(command("cancel Browser fill"))
            failure = browser_reply(pending)
            assert failure["ok"] is False and "fields" not in failure
            assert browser_reply(browser(fill))["ok"] is False
            pending = browser(dict(fill, token=pair()))
            assert command("allow Browser fill") == ["ALLOWED"]
            assert browser_reply(pending)["fields"] == {"username": USERNAME}
            print("PASS native host: old fill canceled, fresh pairing and approval required", flush=True)

            assert json.loads(allow(login_field(vault, item), "CLI • get"))["username"] == USERNAME
            pending = login_field(vault, item)
            vault, _ = session(command("cancel CLI • get"))
            output, error = pending.communicate(timeout=8)
            assert pending.returncode in (3, 4) and not output and error
            assert json.loads(allow(login_field(vault, item), "CLI • get"))["username"] == USERNAME
            print("PASS CLI: pending disclosure canceled without output, new approval succeeds", flush=True)

            ssh = ["/usr/bin/ssh-add", "-T", "fixture.pub"]
            allow(launch(ssh), "SSH signing")
            pending = launch(ssh)
            session(command("cancel SSH signing"))
            output, error = pending.communicate(timeout=8)
            assert pending.returncode == 1 and not output and error
            allow(launch(ssh), "SSH signing")
            print("PASS OpenSSH: pending signature denied after reopen, new approval succeeds", flush=True)

            service.stdin.write(b"stop\n")
            service.stdin.flush()
            assert service.wait(timeout=5) == 0
        finally:
            for process in [*clients, service]:
                if process.poll() is None:
                    process.kill()
                    process.wait()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", type=Path, help="Vaulta bundle built from the local FFI source")
    parser.add_argument("--profile", choices=("debug", "release"), default="debug")
    parser.add_argument("--require-ip-denial", action="store_true",
                        help="Require denied IPv4 and IPv6 socket connects before testing IPC")
    args = parser.parse_args()
    if args.require_ip_denial:
        require_ip_denial()
    app = args.app.resolve(strict=True)
    subprocess.run(["/usr/bin/codesign", "--verify", "--deep", "--strict", app], check=True)
    with tempfile.TemporaryDirectory(prefix="v-lock.", dir="/private/tmp") as temporary:
        root = Path(temporary)
        fixture = root / "fixture"
        sources = ROOT / "apps/macos/Sources"
        subprocess.run([
            "/usr/bin/swiftc", "-I", sources / "vault_ffiFFI", "-L", ROOT / "target" / args.profile,
            "-lvault_ffi", sources / "VaultBridge/vault_ffi.swift",
            Path(__file__).with_name("ConnectorLocks.swift"), "-o", fixture,
        ], check=True)
        exercise(app, root, fixture)


if __name__ == "__main__":
    main()
