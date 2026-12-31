import CoreGraphics
import Foundation
import ImageIO

enum LocalFile {
    static let maximum = 10 * 1024 * 1024

    enum Content {
        case pdf(CGImage, pages: Int)
        case image(CGImage)
        case text(String)
        case unsupported
        case damaged
    }

    static func decodedBytes(_ encoded: String) -> Data? {
        guard encoded.utf8.count <= (maximum + 2) / 3 * 4,
              let bytes = Data(base64Encoded: encoded), bytes.count <= maximum
        else { return nil }
        return bytes
    }

    static func preview(_ encoded: String, page index: Int) -> Content {
        guard let data = decodedBytes(encoded) else { return .damaged }
        if data.starts(with: Data("%PDF-".utf8)), let provider = CGDataProvider(data: data as CFData),
           let doc = CGPDFDocument(provider), let image = page(doc, index: index) {
            return .pdf(image, pages: doc.numberOfPages)
        }
        if let image = image(data) { return .image(image) }
        if let text = String(data: data, encoding: .utf8) { return .text(text) }
        return .unsupported
    }

    // Only rasterized pages leave Core Graphics. No Quick Look, external links or disk-backed URL.
    static func page(_ pdf: CGPDFDocument, index: Int) -> CGImage? {
        guard let page = pdf.page(at: index) else { return nil }
        let box = page.getBoxRect(.mediaBox)
        guard box.width > 0, box.height > 0, box.width.isFinite, box.height.isFinite else { return nil }
        let rect = CGRect(x: 0, y: 0, width: 1400, height: 1800)
        guard let ctx = CGContext(data: nil, width: 1400, height: 1800, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(rect)
        ctx.concatenate(page.getDrawingTransform(.mediaBox, rect: rect, rotate: 0, preserveAspectRatio: true))
        ctx.drawPDFPage(page)
        return ctx.makeImage()
    }

    static func image(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(source), ["public.png","public.jpeg"].contains(type as String)
        else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 2048,
            kCGImageSourceCreateThumbnailWithTransform: true
        ] as CFDictionary)
    }
}
