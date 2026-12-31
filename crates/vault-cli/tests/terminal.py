"""Drive the real CLI with a controlling terminal and separate data pipes."""
import fcntl
import json
import os
import select
import signal
import subprocess
import sys
import termios

CLI = sys.argv[1]
PASSWORD = b"synthetic-password"
PROMPT = b"Master password: "


master, slave = os.openpty()
os.setsid()
fcntl.ioctl(slave, termios.TIOCSCTTY, 0)
original = termios.tcgetattr(slave)


def terminal(*args, keys=None, code=0, interrupt=None):
    with subprocess.Popen([CLI, *args], stdin=slave, stdout=subprocess.PIPE,
                          stderr=subprocess.PIPE) as child:
        try:
            transcript = b""
            if keys is not None:
                while len(transcript) < len(PROMPT):
                    assert select.select([master], [], [], 3)[0], "missing prompt"
                    transcript += os.read(master, 256)
                assert transcript == PROMPT
                assert not termios.tcgetattr(slave)[3] & termios.ECHO
                os.write(master, keys)
                if interrupt is not None:
                    child.send_signal(interrupt)

            try:
                out, err = child.communicate(timeout=10)
            except subprocess.TimeoutExpired as exc:
                echo = bool(termios.tcgetattr(slave)[3] & termios.ECHO)
                raise AssertionError(
                    f"{args[0]} timed out (signal={interrupt}, echo={echo})"
                ) from exc
            while select.select([master], [], [], 0)[0]:
                transcript += os.read(master, 256)
            assert termios.tcgetattr(slave) == original
            assert transcript.strip() == (PROMPT.strip() if keys is not None else b"")
            assert child.returncode == code, (args[0], child.returncode)
            assert PASSWORD not in err + out and b"wrong-pass" not in err + out
            if code < 0:
                assert not out and not err
            elif code:
                assert not out and err.startswith(b"vaulta: ")
            elif out:
                return json.loads(out)
        finally:
            if child.poll() is None:
                child.kill()


def receive(args, expected, code):
    with subprocess.Popen([CLI, *args], stdout=subprocess.PIPE, stderr=subprocess.PIPE) as cli:
        result = subprocess.run(["/bin/cat"], stdin=cli.stdout, capture_output=True,
                                check=True, timeout=8)
        assert cli.wait(timeout=3) == code
        assert result.stdout == expected
        assert PASSWORD not in cli.stderr.read()


def reject_on_terminal(*args):
    result = subprocess.run([CLI, *args], stdin=slave, stdout=slave, stderr=slave, timeout=5)
    assert result.returncode == 2
    transcript = b""
    while select.select([master], [], [], 0)[0]:
        transcript += os.read(master, 256)
    assert transcript.strip() == b"vaulta: invalid command, configuration or input; see vaulta --help"
    assert termios.tcgetattr(slave) == original


path = "interactive.kdbx"
session = terminal("create", path, keys=PASSWORD + b"\n")
terminal("configure")
assert terminal("status")["vault"] == session["vault"]
entry = subprocess.check_output([CLI, "add"], input=json.dumps({
    "title": "Demo", "kind": "login", "username": "alice",
    "password": PASSWORD.decode()
}).encode())
get = ["get", json.loads(entry)["id"], "--fields", "username"]
reject_on_terminal("attachment", get[1], "synthetic-private-name")
reject_on_terminal("unlock", path, "--password-stdin")
reject_on_terminal("unlock", path, "--synthetic-invalid-option")
receive(get, b'{"username":"alice"}\n', 0)
receive(get + ["--template", "user={{username}}"], b"user=alice\n", 0)
terminal("lock")
receive(get, b"", 3)
terminal("get", get[1], "--fields", "password", code=3)
for keys, code in [(b"\n", 2), (b"wrong-pass\n", 6), (b"\x04", 7), (PASSWORD + b"\x04", 7),
                   (PASSWORD + b"\x03", 7)]:
    terminal("reauth", path, keys=keys, code=code)
    assert terminal("status", "--all") == {"locked": True, "vaults": []}
for sig in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
    for keys in (b"", PASSWORD[:1], PASSWORD):
        terminal("reauth", path, keys=keys, interrupt=sig, code=-sig)
        assert terminal("status", "--all") == {"locked": True, "vaults": []}
fresh = terminal("reauth", path, keys=PASSWORD + b"\n")
assert fresh["vault"] != session["vault"]
receive(get, b"", 3)
terminal("--vault", fresh["vault"], "configure")
receive(get, b'{"username":"alice"}\n', 0)
terminal("lock")
