"""Reject known synthetic markers without printing their values or the containing line."""
import pathlib
import sys

MARKERS = (
    b"fixture-secret", b"secret-fixture", b"vaulta-synthetic-only",
    b"synthetic-password", b"synthetic private", b"JBSWY3DPEHPK3PXP",
    b"SyntheticSecret91", b"SyntheticMaster43", b"otpauth-migration://",
    b"-----BEGIN OPENSSH PRIVATE KEY-----", b"otpauth://totp/",
)


def main(paths):
    emit = paths[:1] == ["--emit"]
    if emit:
        paths = paths[1:]
        if len(paths) != 1:
            return 2
    if not paths:
        return 2
    for path in paths:
        # Emit exactly the bytes inspected, never a second read from a log
        # that a child of the checked command could still be writing to.
        data = pathlib.Path(path).read_bytes()
        if any(marker in data for marker in MARKERS):
            print("Synthetic secret detected. Withholding log.", file=sys.stderr)
            return 1
        if emit:
            sys.stdout.buffer.write(data)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
