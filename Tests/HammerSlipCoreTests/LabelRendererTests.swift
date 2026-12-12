import CoreGraphics
import XCTest
@testable import HammerSlipCore

/// Rows of the image that have ink, and the ink's box.
struct Ink {
    let width: Int, height: Int
    let pixels: [UInt8]

    init(_ img: CGImage) {
        width = img.width
        height = img.height
        var buf = [UInt8](repeating: 255, count: width * height)
        let ctx = CGContext(data: &buf, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: width, height: height))
        pixels = buf
    }

    func black(_ x: Int, _ y: Int) -> Bool { pixels[y * width + x] < 128 }

    /// Bands of rows with ink, top to bottom: [(first row, last row)].
    var bands: [(Int, Int)] {
        var out: [(Int, Int)] = []
        var start: Int?
        for y in 0..<height {
            let has = (0..<width).contains { black($0, y) }
            if has && start == nil { start = y }
            if !has, let s = start { out.append((s, y - 1)); start = nil }
        }
        if let s = start { out.append((s, height - 1)) }
        return out
    }

    var box: (minX: Int, minY: Int, maxX: Int, maxY: Int)? {
        var minX = Int.max, minY = Int.max, maxX = -1, maxY = -1
        for y in 0..<height { for x in 0..<width where black(x, y) {
            minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
        } }
        return maxX < 0 ? nil : (minX, minY, maxX, maxY)
    }
}

final class LabelRendererTests: XCTestCase {
    func testDefaultLabelIsBlackAndWhiteAndCentered() {
        let img = LabelRenderer.render(username: "buyer_username", label: LabelConfig())
        XCTAssertEqual(img.width, 696)
        XCTAssertEqual(img.height, 271)
        let ink = Ink(img)
        XCTAssertTrue(ink.pixels.allSatisfy { $0 == 0 || $0 == 255 })
        guard let b = ink.box else { return XCTFail("nothing drawn") }
        XCTAssertGreaterThan(b.maxX - b.minX, 500, "the name should fill most of the width")
        XCTAssertGreaterThanOrEqual(b.minX, 16)
        XCTAssertLessThanOrEqual(b.maxX, 696 - 16)
        XCTAssertLessThanOrEqual(abs((b.minX + b.maxX) / 2 - 348), 3, "centered across")
    }

    func testThreeLinesWithLineTwoHalfwayBetween() {
        let img = LabelRenderer.render(username: "tidepodsgud", label: LabelConfig(), item: "FREE XBOX",
                                       giveaway: true, footer: "Thanks for watching!")
        let bands = Ink(img).bands
        XCTAssertEqual(bands.count, 3, "\(bands)")
        if bands.count == 3 {
            let gapAbove = bands[1].0 - bands[0].1, gapBelow = bands[2].0 - bands[1].1
            XCTAssertLessThanOrEqual(abs(gapAbove - gapBelow), 2, "\(bands)")
            XCTAssertLessThanOrEqual(bands[2].1, 271 - 16)
        }
    }

    func testLongNameSplitsOntoTwoLines() {
        let img = LabelRenderer.render(username: "the_very_long_username_here", label: LabelConfig(),
                                       item: "Pokemon booster pack", footer: "HoneyDab3D")
        // Two name lines, item, bottom line (an underscore hanging below line 1 can show as
        // a band of its own).
        let bands = Ink(img).bands
        XCTAssertTrue((4...5).contains(bands.count), "\(bands)")
        let oneLine = LabelRenderer.render(username: "the_very_long_username_here", label: LabelConfig(),
                                           item: "Pokemon booster pack", footer: "HoneyDab3D", size: (2000, 271))
        XCTAssertEqual(Ink(oneLine).bands.count, 3, "fits on one line on a very wide label")
    }

    func testEverySizeDraws() {
        for s in LabelSizes.all {
            for portrait in [false, true] {
                let p = s.pixels(portrait: portrait)
                let img = LabelRenderer.render(username: "someone", label: LabelConfig(), item: "Thing",
                                               footer: "Shop", size: p)
                XCTAssertEqual(img.width, p.width)
                XCTAssertEqual(img.height, p.height)
                XCTAssertNotNil(Ink(img).box, s.key)
            }
        }
    }

    func testRotations() {
        let img = LabelRenderer.render(username: "x", label: LabelConfig())
        let r = ImageTools.rotated90(img)
        XCTAssertEqual([r.width, r.height], [271, 696])
        let a = Ink(img), b = Ink(r)
        // A quarter turn counterclockwise: pixel (x, y) moves to (y, width - 1 - x).
        for (x, y) in [(100, 50), (348, 135), (600, 200)] {
            XCTAssertEqual(a.black(x, y), b.black(y, 696 - 1 - x))
        }
        let f = Ink(ImageTools.rotated180(img))
        XCTAssertEqual(a.black(348, 135), f.black(696 - 1 - 348, 271 - 1 - 135))
    }

    func testPDFIsThePageSize() throws {
        let img = LabelRenderer.render(username: "x", label: LabelConfig())
        let url = try ImageTools.labelPDF(img, pageMM: (62, 29))
        defer { try? FileManager.default.removeItem(at: url) }
        let doc = CGPDFDocument(url as CFURL)!
        let box = doc.page(at: 1)!.getBoxRect(.mediaBox)
        XCTAssertEqual(box.width, 732 * 72 / 300, accuracy: 0.01)
        XCTAssertEqual(box.height, 343 * 72 / 300, accuracy: 0.01)
    }

    /// For the build's side-by-side comparison with the Python version's labels: draws every
    /// case in tools/label_cases.json into LABEL_OUT.
    func testExportComparisonCases() throws {
        let env = ProcessInfo.processInfo.environment
        guard let casesPath = env["LABEL_CASES"], let out = env["LABEL_OUT"] else {
            throw XCTSkip("LABEL_CASES / LABEL_OUT not set")
        }
        let cases = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: casesPath))) as! [[String: Any]]
        try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
        for c in cases {
            var lc = LabelConfig()
            lc.showAtSign = (c["show_at_sign"] as? Bool) ?? true
            let size = LabelSizes.get((c["size"] as? String) ?? "29x62mm")
            let img = LabelRenderer.render(username: c["username"] as! String, label: lc,
                                           item: (c["item"] as? String) ?? "",
                                           giveaway: (c["giveaway"] as? Bool) ?? false,
                                           footer: (c["footer"] as? String) ?? "",
                                           size: size.pixels(portrait: (c["portrait"] as? Bool) ?? false))
            try ImageTools.savePNG(img, to: URL(fileURLWithPath: out).appendingPathComponent("swift_\(c["name"] as! String).png"))
        }
    }
}
