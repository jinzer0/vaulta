"""Check attachment preflight using macOS's native WebDAV filesystem."""

from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import os
from pathlib import Path
import re
import signal
import subprocess
import sys
import tempfile
import threading
from urllib.parse import unquote, urlsplit
from xml.etree import ElementTree as ET

payloads = {
    "/control.txt": b"Vaulta synthetic WebDAV control\n",
    "/attachment.txt": b"Vaulta synthetic network attachment fixture\n",
}
requests = []
request_lock = threading.Lock()
last_modified = "Thu, 01 Jan 2026 00:00:00 GMT"
test_name = "attachmentRejectsRealNetworkVolume"


def require(condition, message):
    if not condition:
        raise SystemExit(message)


class WebDAV(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *args):
        pass

    def path_name(self):
        path = unquote(urlsplit(self.path).path)
        path = path.rstrip("/") or "/"
        with request_lock:
            requests.append((self.command, path))
        return path

    def send_entity(self, status, body=b"", *, omit_body=False, length=None, headers=()):
        self.send_response(status)
        self.send_header("Content-Length", str(len(body) if length is None else length))
        for key, value in headers:
            self.send_header(key, value)
        self.end_headers()
        if body and not omit_body:
            self.wfile.write(body)

    def do_OPTIONS(self):
        self.path_name()
        self.send_entity(200, headers=(("DAV", "1"), ("Allow", "OPTIONS, PROPFIND, GET, HEAD")))

    def do_PROPFIND(self):
        path = self.path_name()
        size = int(self.headers.get("Content-Length", 0))
        if size:
            self.rfile.read(size)
        if path != "/" and path not in payloads:
            self.send_entity(404)
            return
        ns = "{DAV:}"
        top = ET.Element(ns + "multistatus")
        paths = [path]
        if path == "/" and self.headers.get("Depth") != "0":
            paths += list(payloads)
        for item in paths:
            response = ET.SubElement(top, ns + "response")
            ET.SubElement(response, ns + "href").text = item
            propstat = ET.SubElement(response, ns + "propstat")
            prop = ET.SubElement(propstat, ns + "prop")
            ET.SubElement(prop, ns + "creationdate").text = "2026-01-01T00:00:00Z"
            ET.SubElement(prop, ns + "displayname").text = item.rsplit("/", 1)[-1] or "Vaulta fixture"
            ET.SubElement(prop, ns + "getlastmodified").text = last_modified
            ET.SubElement(prop, ns + "getetag").text = '"vaulta-fixture"'
            ET.SubElement(prop, ns + "getcontenttype").text = "httpd/unix-directory" if item == "/" else "text/plain"
            if item != "/":
                ET.SubElement(prop, ns + "getcontentlength").text = str(len(payloads[item]))
            resource = ET.SubElement(prop, ns + "resourcetype")
            if item == "/":
                ET.SubElement(resource, ns + "collection")
            ET.SubElement(propstat, ns + "status").text = "HTTP/1.1 200 OK"
        data = ET.tostring(top, encoding="utf-8", xml_declaration=True)
        self.send_entity(207, data, headers=(("Content-Type", "application/xml; charset=utf-8"),))

    def do_GET(self):
        path = self.path_name()
        if path not in payloads:
            self.send_entity(404, omit_body=self.command == "HEAD")
            return
        payload = payloads[path]
        headers = [("Content-Type", "text/plain"), ("Last-Modified", last_modified), ("Accept-Ranges", "bytes"),
                   ("ETag", '"vaulta-fixture"')]
        part = re.fullmatch(r"bytes=(\d+)-(\d*)", self.headers.get("Range", ""))
        status = 200
        if part:
            lower = int(part[1])
            upper = min(int(part[2]) if part[2] else len(payload) - 1, len(payload) - 1)
            if lower > upper:
                self.send_entity(416, headers=(("Content-Range", f"bytes */{len(payload)}"),))
                return
            headers.append(("Content-Range", f"bytes {lower}-{upper}/{len(payload)}"))
            payload = payload[lower:upper + 1]
            status = 206
        self.send_entity(status, payload, omit_body=self.command == "HEAD", headers=headers)

    do_HEAD = do_GET


def main():
    if len(sys.argv) != 1 or sys.platform != "darwin":
        raise SystemExit("Run this fixture without arguments on macOS after building the Swift bridge.")

    def terminate(signum, _frame):
        raise SystemExit(128 + signum)

    signal.signal(signal.SIGTERM, terminate)
    server = ThreadingHTTPServer(("127.0.0.1", 0), WebDAV)
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    mount_dir = Path(tempfile.mkdtemp(prefix="vaulta-network-attachment.", dir="/private/tmp"))
    try:
        mount = subprocess.run(
            ["/sbin/mount_webdav", "-S", "-o", "rdonly,nobrowse", f"http://127.0.0.1:{server.server_port}/", mount_dir],
            capture_output=True, timeout=20
        )
        if mount.returncode != 0:
            print(mount.stderr.decode(errors="replace").strip())
            print("Mount did not succeed. Synthetic requests:", requests)
            sys.exit(2)
        require(os.path.ismount(mount_dir), "The operating system did not mount the fixture.")
        require((mount_dir / "control.txt").read_bytes() == payloads["/control.txt"],
                "The first control did not return the expected bytes.")
        with request_lock:
            require(("GET", "/control.txt") in requests, "The server did not observe the control GET.")
            require(("GET", "/attachment.txt") not in requests, "The attachment was read before testing.")
        print("PASS native read-only WebDAV mount and separate GET control", flush=True)

        environment = dict(os.environ, VAULTA_TEST_NETWORK_ATTACHMENT_FIXTURE=str(mount_dir / "attachment.txt"))
        repository = Path(__file__).resolve().parents[2]
        test = subprocess.run(["swift", "test", "--package-path", "apps/macos", "--filter", test_name],
                              cwd=repository, env=environment, capture_output=True, text=True, timeout=300)
        sys.stdout.write(test.stdout)
        sys.stderr.write(test.stderr)
        test.check_returncode()
        require(f"Test {test_name}() passed after" in test.stdout,
                "The network-volume Swift test did not report a passing result.")
        with request_lock:
            require(("GET", "/attachment.txt") not in requests, "A rejected attachment requested a payload.")
        print("PASS Vaulta rejected the network fixture before a payload GET", flush=True)
        require((mount_dir / "attachment.txt").read_bytes() == payloads["/attachment.txt"],
                "The attachment control did not return the expected bytes.")
        with request_lock:
            require(("GET", "/attachment.txt") in requests, "The server did not observe the attachment control GET.")
        print("PASS direct read of the same fixture issued a GET after the rejection test", flush=True)
    finally:
        try:
            if os.path.ismount(mount_dir):
                try:
                    subprocess.run(["/sbin/umount", mount_dir], capture_output=True, check=True, timeout=10)
                except (subprocess.CalledProcessError, subprocess.TimeoutExpired):
                    subprocess.run(["/sbin/umount", "-f", mount_dir], check=True, timeout=10)
            require(not os.path.ismount(mount_dir), "The temporary WebDAV volume remained mounted.")
            mount_dir.rmdir()
        finally:
            server.shutdown()
            server.server_close()
    print("PASS temporary WebDAV volume unmounted and removed", flush=True)


if __name__ == "__main__":
    main()
