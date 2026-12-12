import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Turning, saving and PDF-ing label images.
public enum ImageTools {
    static func context(_ w: Int, _ h: Int) -> CGContext {
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceGray(),
                            bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        ctx.interpolationQuality = .none
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        return ctx
    }

    /// Turned a quarter turn counterclockwise (like Pillow's rotate(90, expand=True)).
    public static func rotated90(_ img: CGImage) -> CGImage {
        let w = img.width, h = img.height
        let ctx = context(h, w)
        ctx.translateBy(x: CGFloat(h), y: 0)
        ctx.rotate(by: .pi / 2)
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()!
    }

    /// Upside down (the "Flip upside down" setting).
    public static func rotated180(_ img: CGImage) -> CGImage {
        let w = img.width, h = img.height
        let ctx = context(w, h)
        ctx.translateBy(x: CGFloat(w), y: CGFloat(h))
        ctx.rotate(by: .pi)
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()!
    }

    public static func pngData(_ img: CGImage) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data as CFMutableData,
                                                          UTType.png.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(dest, img, nil)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }

    public static func savePNG(_ img: CGImage, to url: URL) throws {
        guard let data = pngData(img) else { throw AppError("couldn't make the label image") }
        try data.write(to: url, options: .atomic)
    }

    public static func loadPNG(_ url: URL) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    /// A copy of every label, in the files folder's printed_labels folder.
    @discardableResult
    public static func saveCopy(_ img: CGImage, username: String, folder: URL = AppInfo.labelsDir) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let safe = String(username.filter { $0.isLetter || $0.isNumber || "-_.".contains($0) }.prefix(40))
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd_HHmmss"
        let url = folder.appendingPathComponent("\(f.string(from: Date()))_\(safe).png")
        try savePNG(img, to: url)
        return url
    }

    /// A one-page PDF exactly the page's size (width, height in mm), with the label image
    /// centered on it at 300 dpi, so nothing gets scaled or cropped.
    public static func labelPDF(_ img: CGImage, pageMM: (Double, Double), dpi: Double = 300) throws -> URL {
        let wpx = (pageMM.0 / 25.4 * dpi).rounded(), hpx = (pageMM.1 / 25.4 * dpi).rounded()
        let s = 72.0 / dpi
        var box = CGRect(x: 0, y: 0, width: wpx * s, height: hpx * s)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("hammerslip_label_\(UUID().uuidString).pdf")
        guard let ctx = CGContext(url as CFURL, mediaBox: &box, nil) else {
            throw AppError("couldn't make the label PDF")
        }
        ctx.beginPDFPage(nil)
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(box)
        var iw = Double(img.width), ih = Double(img.height)
        if iw > wpx || ih > hpx {                  // too big for the page: shrink to fit
            let f = min(wpx / iw, hpx / ih)
            iw = (iw * f).rounded(.down)
            ih = (ih * f).rounded(.down)
        }
        let x = ((wpx - iw) / 2).rounded(.down), y = ((hpx - ih) / 2).rounded(.down)
        ctx.interpolationQuality = .none
        ctx.draw(img, in: CGRect(x: x * s, y: (hpx - y - ih) * s, width: iw * s, height: ih * s))
        ctx.endPDFPage()
        ctx.closePDF()
        return url
    }
}
