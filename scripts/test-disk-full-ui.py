"""Fill the disposable APFS image on request from the Xcode UI fixture."""

import ctypes as c
import errno
import os
import plistlib
import pwd
import re
import signal
import stat
import struct
import subprocess
import sys
import time
from contextlib import ExitStack


UID = os.geteuid()
MIB = 1024 * 1024
LIMIT = 128 * MIB
DIRECTORY = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW
CREATE = os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW
FIXTURE = re.compile(r"(/private/tmp/vaulta-test\.[A-Za-z0-9]{8})/DerivedData/Build/Products/Debug/"
                     r"Vaulta\.app/Contents/MacOS/Vaulta")
HOME_KEY = b"CFFIXED_USER_HOME="


def require(ok, message):
    if not ok:
        raise SystemExit(message)


def private_directory(info):
    return info.st_uid == UID and info.st_mode == stat.S_IFDIR | 0o700


def output(*args):
    return subprocess.check_output(args, stderr=subprocess.DEVNULL, text=True, timeout=5)


def image_device(run, device):
    work = f"/private/tmp/vaulta-enospc.{run}"
    volume = f"{work}/volume"
    image_path = f"{work}/test.sparseimage"
    backing = os.lstat(work)
    image = os.lstat(image_path)
    require(private_directory(backing) and stat.S_ISREG(image.st_mode) and image.st_uid == UID
            and image.st_nlink == 1 and image.st_size <= 144 * MIB, "Invalid disposable disk image.")
    raw = subprocess.check_output(("/usr/bin/hdiutil", "info", "-plist"),
                                  stderr=subprocess.DEVNULL, timeout=5)
    images = plistlib.loads(raw).get("images", ())
    matches = [item for item in images if private_path(item.get("image-path", "")) == image_path]
    require(len(matches) == 1, "Expected one attached disposable image.")
    entities = matches[0].get("system-entities", ())
    require(any(entry.get("dev-entry") == device and private_path(entry.get("mount-point", "")) == volume
                for entry in entities), "The mounted device does not belong to the disposable image.")
    whole_disk = entities[0].get("dev-entry", "")
    require(re.fullmatch(r"/dev/disk[0-9]+", whole_disk) and stat.S_ISBLK(os.lstat(whole_disk).st_mode),
            "Expected the disposable image's whole disk device.")
    return work, volume, whole_disk


def open_volume(resources, run, device):
    work, volume, _ = image_device(run, device)
    fd = os.open(volume, DIRECTORY)
    resources.callback(os.close, fd)
    mounted = os.fstat(fd)
    node = os.lstat(device)
    capacity = os.fstatvfs(fd)
    require(stat.S_ISBLK(node.st_mode) and node.st_rdev == mounted.st_dev != os.stat(work).st_dev
            and 64 * MIB <= capacity.f_blocks * capacity.f_frsize <= LIMIT
            and any(line.startswith(f"{device} on {volume} (")
                    for line in output("/sbin/mount", "-t", "apfs").splitlines()),
            "Expected the bounded APFS device at the private mountpoint.")
    return fd


def private_path(path):
    # Darwin process info and Foundation can use the public aliases.
    return "/private" + path if path.startswith(("/tmp/", "/var/")) else path


def home_from_args(raw, executable):
    # KERN_PROCARGS2 contains argc, the executable, NUL padding, argv, then envp.
    if len(raw) <= 4:
        return None
    argc, = struct.unpack_from("@i", raw)
    path, _, tail = raw[4:].partition(b"\0")
    if argc < 1 or private_path(os.fsdecode(path)) != executable:
        return None
    fields = tail.lstrip(b"\0").split(b"\0", argc)
    if len(fields) != argc + 1:
        return None
    homes = [entry[len(HOME_KEY):] for entry in fields[-1].split(b"\0") if entry.startswith(HOME_KEY)]
    if len(homes) == 1:
        return private_path(os.fsdecode(homes[0]))
    return None


def marker_homes(run):
    name = f"vaulta-apfs-{run}"
    container = os.path.join(pwd.getpwuid(UID).pw_dir, "Library/Containers",
                             "dev.vaulta.experimental.uitests.xctrunner/Data/tmp")
    user_temp = output("/usr/bin/getconf", "DARWIN_USER_TEMP_DIR").strip()
    return {os.path.join(os.path.realpath(root), name) for root in (container, user_temp)}


def validate_exact_app(bundle):
    bundle = private_path(os.path.realpath(bundle))
    executable = os.path.join(bundle, "Contents/MacOS/Vaulta")
    require(bundle.endswith(".app") and os.path.realpath(executable) == executable
            and stat.S_ISREG(os.stat(executable).st_mode) and os.access(executable, os.X_OK),
            "Expected a regular Vaulta executable inside the exact app.")
    subprocess.run(("/usr/bin/codesign", "--verify", "--strict", "--deep", bundle),
                   check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=10)
    return executable


def fixture_home(lib, expected_homes, exact_executable=None):
    candidates = subprocess.run(("/usr/bin/pgrep", "-x", "-u", str(UID), "-U", str(UID), "Vaulta"),
                                stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=5)
    require(candidates.returncode in (0, 1), "Could not look up the Xcode UI fixture.")
    matches = []
    for pid in map(int, candidates.stdout.split()):
        executable = c.create_string_buffer(4096)  # PROC_PIDPATHINFO_MAXSIZE
        if lib.proc_pidpath(pid, executable, len(executable)) <= 0:
            continue
        path = private_path(os.fsdecode(executable.value))
        if exact_executable is not None:
            if path != exact_executable:
                continue
        else:
            fixture = FIXTURE.fullmatch(path)
            if not fixture:
                continue
            try:
                if not private_directory(os.lstat(fixture[1])):
                    continue
            except FileNotFoundError:
                continue  # Another disposable UI run can exit during the lookup.

        # Read process arguments only after checking the real executable path.
        mib = (c.c_int * 3)(1, 49, pid)  # CTL_KERN, KERN_PROCARGS2
        size = c.c_size_t()
        if lib.sysctl(mib, len(mib), None, c.byref(size), None, 0) or size.value > os.sysconf("SC_ARG_MAX"):
            continue
        raw = c.create_string_buffer(size.value)
        if lib.sysctl(mib, len(mib), raw, c.byref(size), None, 0):
            continue
        home = home_from_args(raw.raw[:size.value], path)
        if home in expected_homes and os.path.realpath(home) == home:
            matches.append(home)
    require(len(matches) <= 1, "Multiple Xcode UI fixtures matched the disk-full run.")
    return matches[0] if matches else None


def wait_for(probe, seconds, message):
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        result = probe()
        if result:
            return result
        time.sleep(0.1)
    raise SystemExit(message)


def marker(home, name):
    try:
        info = os.stat(name, dir_fd=home, follow_symlinks=False)
    except FileNotFoundError:
        return False
    require(stat.S_ISREG(info.st_mode) and info.st_uid == UID and info.st_nlink == 1 and info.st_size == 0,
            "Unsafe disk-full request marker.")
    return True


def fill(fd):
    block = memoryview(os.urandom(MIB))
    remaining = LIMIT
    for chunk in (MIB, 4096):
        try:
            while remaining:
                written = os.write(fd, block[:min(chunk, remaining)])
                require(written > 0, "APFS filler made no write progress.")
                remaining -= written
            os.fsync(fd)
        except OSError as error:
            if error.errno != errno.ENOSPC:
                raise
            if chunk == 4096 or not remaining:
                return
    raise SystemExit("Reached the APFS write limit without ENOSPC.")


def run_fixture(exact_executable=None):
    run = os.environ.get("VAULTA_ENOSPC_RUN", "")
    device = os.environ.get("VAULTA_ENOSPC_DEVICE", "")
    require(sys.platform == "darwin" and UID != 0 and os.environ.get("VAULTA_ENOSPC_FS") == "APFS"
            and re.fullmatch(r"[A-Za-z0-9]{10}", run) and re.fullmatch(r"/dev/disk[0-9]+s[0-9]+", device),
            "Run scripts/test-disk-full.sh --apfs --ui to prepare the disposable volume.")
    with ExitStack() as resources:
        volume = open_volume(resources, run, device)
        lib = c.CDLL("/usr/lib/libSystem.B.dylib")
        lib.proc_pidpath.argtypes = (c.c_int, c.c_void_p, c.c_uint32)
        lib.sysctl.argtypes = (c.POINTER(c.c_int), c.c_uint, c.c_void_p, c.POINTER(c.c_size_t),
                               c.c_void_p, c.c_size_t)
        expected_homes = marker_homes(run)
        path = wait_for(lambda: fixture_home(lib, expected_homes, exact_executable),
                        300, "Timed out locating the Xcode UI fixture.")
        home = os.open(path, DIRECTORY)
        resources.callback(os.close, home)
        require(private_directory(os.fstat(home)), "Expected a private XCTest marker directory.")
        wait_for(lambda: marker(home, "fill"), 60, "Timed out waiting for the APFS fill request.")

        name = "vaulta-enospc-filler"
        filler = os.open(name, CREATE, 0o600, dir_fd=volume)
        try:
            require(os.fstat(filler).st_dev == os.fstat(volume).st_dev, "Unexpected APFS filler device.")
            fill(filler)
            os.close(os.open("filled", CREATE, 0o600, dir_fd=home))
            wait_for(lambda: marker(home, "free"), 60, "Timed out waiting for the APFS free request.")
        finally:
            os.close(filler)
            os.unlink(name, dir_fd=volume)
        os.close(os.open("freed", CREATE, 0o600, dir_fd=home))


def stop(_signum, _frame):
    raise SystemExit(1)


if __name__ == "__main__":
    signal.signal(signal.SIGTERM, stop)
    try:
        if sys.argv[1:] == ["--detach-device"]:
            run = os.environ.get("VAULTA_ENOSPC_RUN", "")
            device = os.environ.get("VAULTA_ENOSPC_DEVICE", "")
            require(sys.platform == "darwin" and UID != 0 and re.fullmatch(r"[A-Za-z0-9]{10}", run)
                    and re.fullmatch(r"/dev/disk[0-9]+(?:s[0-9]+)*", device), "Invalid disposable image lookup.")
            print(image_device(run, device)[2])
        elif len(sys.argv) == 3 and sys.argv[1] == "--exact-app":
            run_fixture(validate_exact_app(sys.argv[2]))
        else:
            require(len(sys.argv) == 1, "Invalid APFS UI helper arguments.")
            run_fixture()
    except (OSError, subprocess.SubprocessError):
        sys.exit("The APFS UI fill helper could not complete the disk-full handshake.")
