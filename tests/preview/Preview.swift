import CoreGraphics
import Darwin
import Foundation

private func check(_ condition: Bool, line: Int = #line) {
    if !condition {
        fputs("Preview verification failed at Preview.swift line \(line)\n", stderr)
        exit(1)
    }
}

@main
private struct PreviewProbe {
    static func main() {
        let mode = CommandLine.arguments.last
        check(mode == "control" || mode == "denied")
        let home = FileManager.default.currentDirectoryPath
        check(home.hasPrefix("/private/tmp/vaulta-preview."))
        let text = "vaulta-synthetic-only\n문서"
        let bytes = Data(text.utf8)

        // Observe only this empty directory. NOTE_WRITE also catches a
        // temporary file that vanishes before the final directory listing.
        let folder = open(".", O_EVTONLY | O_CLOEXEC)
        let queue = kqueue()
        check(folder >= 0 && queue >= 0)
        defer { close(queue); close(folder) }
        var watch = kevent(ident: UInt(folder), filter: Int16(EVFILT_VNODE),
                           flags: UInt16(EV_ADD | EV_CLEAR), fflags: UInt32(NOTE_WRITE),
                           data: 0, udata: nil)
        check(kevent(queue, &watch, 1, nil, 0, nil) == 0)
        func changed() -> Bool {
            var event = kevent()
            var now = timespec()
            let result = kevent(queue, nil, 0, &event, 1, &now)
            check(result >= 0)
            return result == 1
        }

        // Confirm this same write really works in the control, and is denied
        // by the sandbox rather than an invalid path or missing directory.
        let fd = open("marker.txt", O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        if mode == "control" {
            check(fd >= 0)
            check(bytes.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) } == bytes.count)
            check(close(fd) == 0)
            check((try? Data(contentsOf: URL(fileURLWithPath: "marker.txt"))) == bytes)
            check(unlink("marker.txt") == 0)
        } else {
            check(fd == -1 && (errno == EPERM || errno == EACCES))
        }
        check(changed() == (mode == "control"))

        if case .text(let decoded) = LocalFile.preview(bytes.base64EncodedString(), page: 1) {
            check(decoded == text)
        } else { check(false) }

        let pdf = NSMutableData()
        var rect = CGRect(x: 0, y: 0, width: 100, height: 100)
        guard let consumer = CGDataConsumer(data: pdf),
              let context = CGContext(consumer: consumer, mediaBox: &rect, nil)
        else { check(false); return }
        for gray in [0.0, 1.0] {
            context.beginPDFPage(nil)
            context.setFillColor(gray: gray, alpha: 1)
            context.fill(rect)
            context.endPDFPage()
        }
        context.closePDF()
        let encoded = (pdf as Data).base64EncodedString()
        for page in 1...2 {
            guard case .pdf(let image, let count) = LocalFile.preview(encoded, page: page),
                  let pixels = image.dataProvider?.data,
                  let buffer = CFDataGetBytePtr(pixels)
            else { check(false); return }
            check(count == 2 && image.bitsPerPixel == 32)
            let center = image.height / 2 * image.bytesPerRow + image.width / 2 * 4
            check(buffer[center + 1] == (page == 1 ? 0 : 255))
        }
        check(!changed())
        check((try? FileManager.default.contentsOfDirectory(atPath: home)) == [])
    }
}
