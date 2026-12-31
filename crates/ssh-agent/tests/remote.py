"""Optional loopback-only Git fixture. Run via the ignored Rust test with asyncssh."""
import asyncio
import os
from pathlib import Path
import subprocess
import sys
import asyncssh

AUTH_DENIED = 10


async def serve(process):
    if process.command != "git-upload-pack '/fixture.git'":
        process.exit(1)
        return
    # After protocol v0 ref discovery, ls-remote sends a flush packet before
    # disconnecting. Closing early can terminate the client's write with SIGPIPE.
    process.stdout.write(subprocess.check_output(
        ["git", "upload-pack", "--advertise-refs", "."]
    ))
    try:
        flush = await asyncio.wait_for(process.stdin.readexactly(4), timeout=5)
    except (asyncio.IncompleteReadError, asyncio.TimeoutError):
        process.exit(1)
        return
    process.exit(0 if flush == b"0000" else 1)


async def main():
    host = asyncssh.generate_private_key("ssh-ed25519")
    listener = await asyncssh.listen(
        "127.0.0.1", 0, server_host_keys=[host], authorized_client_keys="authorized",
        process_factory=serve, encoding=None, config=None
    )
    port = listener.get_port()
    Path("hosts").write_bytes(f"[127.0.0.1]:{port} ".encode() + host.export_public_key())
    os.environ["GIT_SSH_COMMAND"] = (
        "ssh -F /dev/null -o BatchMode=yes -o IdentityFile=none "
        "-o StrictHostKeyChecking=yes -o UserKnownHostsFile=hosts "
        "-o GlobalKnownHostsFile=/dev/null -o ConnectTimeout=5"
    )
    try:
        git = await asyncio.create_subprocess_exec(
            "git", "-c", "protocol.version=0", "ls-remote", "--exit-code",
            f"ssh://fixture@127.0.0.1:{port}/fixture.git", "HEAD",
            stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.PIPE,
            env=dict(os.environ, LC_ALL="C"),
        )
        stdout, stderr = await asyncio.wait_for(git.communicate(), 15)
        sys.stdout.buffer.write(stdout)
        sys.stderr.buffer.write(stderr)
        if (git.returncode == 128 and not stdout
                and b"fixture@127.0.0.1: Permission denied (publickey)." in stderr.splitlines()):
            raise SystemExit(AUTH_DENIED)
        # Only the confirmed OpenSSH response can produce the fixture's status.
        raise SystemExit(1 if git.returncode == AUTH_DENIED else git.returncode)
    finally:
        listener.close()
        await listener.wait_closed()


asyncio.run(main())
