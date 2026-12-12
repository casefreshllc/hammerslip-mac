import CoreGraphics
import CoreText
import Foundation

/// Draws the label image: buyer username, item or giveaway title, and an optional bottom line.
///
/// A line-for-line port of the Python version's label.py, so labels look the same:
///   Line 1: the buyer's username (as big as fits; long names split onto two lines).
///   Line 2: the item name; for giveaways the giveaway's title, in bold.
///   Line 3: optional text typed in the app (e.g. your channel name), smaller, at the bottom.
/// The layout was designed on the 2.44" x 1.14" label (696 x 271 dots); on other sizes every
/// measurement is scaled by the label's short side.
public enum LabelRenderer {
    public static let defaultSize = (width: 696, height: 271)

    // MARK: fonts (Arial ships with every Mac; Helvetica if it's ever missing)

    public static func font(bold: Bool, size: Int) -> CTFont {
        let names = bold ? ["Arial-BoldMT", "Helvetica-Bold"] : ["ArialMT", "Helvetica"]
        for n in names {
            let f = CTFontCreateWithName(n as CFString, CGFloat(size), nil)
            if (CTFontCopyPostScriptName(f) as String) == n { return f }
        }
        return CTFontCreateUIFontForLanguage(bold ? .emphasizedSystem : .system,
                                             CGFloat(size), nil)
            ?? CTFontCreateWithName("Helvetica" as CFString, CGFloat(size), nil)
    }

    /// The font actually used (for the self-test report).
    public static func fontName(bold: Bool) -> String {
        CTFontCopyFullName(font(bold: bold, size: 20)) as String
    }

    static func line(_ text: String, _ font: CTFont) -> CTLine {
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String):
                CGColor(gray: 0, alpha: 1),
        ]
        return CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs))
    }

    /// The box Pillow measures for a line of text, relative to where it's drawn (x from the
    /// pen position, y down from the baseline): across, from the pen position to the end of
    /// the text's advance (or the ink, if it reaches further); up and down, the ink itself.
    struct Metrics {
        var left: Double, right: Double, top: Double, bottom: Double
        var width: Double { right - left }
        var height: Double { bottom - top }
    }

    static func metrics(_ text: String, _ font: CTFont) -> Metrics {
        let l = line(text, font)
        var ink = CTLineGetBoundsWithOptions(l, .useGlyphPathBounds)
        if ink.isNull { ink = .zero }
        let advance = Double(CTLineGetTypographicBounds(l, nil, nil, nil))
        return Metrics(left: min(0, Double(ink.minX)), right: max(advance, Double(ink.maxX)),
                       top: -Double(ink.maxY), bottom: -Double(ink.minY))
    }

    // MARK: fitting

    /// Largest font size at which `text` fits inside maxW x maxH.
    static func fit(_ text: String, bold: Bool, maxW: Double, maxH: Double, start: Int,
                    minimum: Int, step: Int) -> Int {
        var size = start
        while size > minimum {
            let b = metrics(text, font(bold: bold, size: size))
            if b.width <= maxW && b.height <= maxH { return size }
            size -= step
        }
        return minimum
    }

    /// Ink box of several lines, each centered, one under the other (like Pillow's
    /// multiline text): top-left coordinates relative to the first line's baseline.
    struct Block {
        var top: Double, bottom: Double, width: Double
        var height: Double { bottom - top }
    }

    static func lineStep(_ font: CTFont, spacing: Int) -> Double {
        Double(CTFontGetAscent(font)) + Double(spacing)
    }

    static func block(_ lines: [String], _ font: CTFont, spacing: Int) -> Block {
        var top = Double.infinity, bottom = -Double.infinity, width = 0.0
        let stepY = lineStep(font, spacing: spacing)
        for (i, l) in lines.enumerated() {
            let b = metrics(l, font)
            if b.height == 0 { continue }
            top = min(top, Double(i) * stepY + b.top)
            bottom = max(bottom, Double(i) * stepY + b.bottom)
            width = max(width, b.width)
        }
        if !top.isFinite { return Block(top: 0, bottom: 0, width: 0) }
        return Block(top: top, bottom: bottom, width: width)
    }

    static func fitMulti(_ lines: [String], maxW: Double, maxH: Double, start: Int, minimum: Int,
                         step: Int, spacing: Int) -> Int {
        var size = start
        while size > minimum {
            let b = block(lines, font(bold: true, size: size), spacing: spacing)
            if b.width <= maxW && b.height <= maxH { return size }
            size -= step
        }
        return minimum
    }

    /// Fit one line in the box: shrink the font, then shorten with … if still too long.
    static func fitLine(_ text: String, bold: Bool, maxW: Double, maxH: Double, start: Int,
                        minimum: Int, step: Int) -> (String, Int) {
        let size = fit(text, bold: bold, maxW: maxW, maxH: maxH, start: start, minimum: minimum,
                       step: step)
        let f = font(bold: bold, size: size)
        var chars = Array(text)
        while chars.count > 1 {
            if metrics(String(chars), f).width <= maxW { break }
            chars = Array(String(chars.dropLast(2)).rstripped) + ["…"]
        }
        return (String(chars), size)
    }

    static func shorten(_ s: String, _ limit: Int) -> String {
        s.count <= limit ? s : String(s.prefix(limit - 1)).rstripped + "…"
    }

    static func timeString(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "h:mm a"
        return f.string(from: date)
    }

    // MARK: drawing

    final class Canvas {
        let w: Int, h: Int
        let ctx: CGContext

        init(width: Int, height: Int) {
            w = width
            h = height
            ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                            bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                            bitmapInfo: CGImageAlphaInfo.none.rawValue)!
            ctx.setFillColor(gray: 1, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            ctx.setShouldAntialias(true)
            ctx.setAllowsFontSmoothing(false)
            ctx.setShouldSmoothFonts(false)
        }

        /// Draw one line with its ink centered across the label and its ink top at `inkTop`
        /// (pixels from the top).
        func draw(_ text: String, _ font: CTFont, inkTop: Double) {
            let b = LabelRenderer.metrics(text, font)
            let x = floor((Double(w) - b.width) / 2) - b.left
            let baseline = (inkTop - b.top).rounded()
            ctx.textPosition = CGPoint(x: x.rounded(), y: Double(h) - baseline)
            CTLineDraw(LabelRenderer.line(text, font), ctx)
        }

        /// Draw one centered line with its ink bottom at `bottom`; returns its ink top.
        func drawCentered(_ text: String, _ font: CTFont, bottom: Double) -> Double {
            let top = bottom - LabelRenderer.metrics(text, font).height
            draw(text, font, inkTop: top)
            return top
        }

        /// Draw centered lines (the name), ink top at `inkTop`; returns the ink bottom.
        func drawBlock(_ lines: [String], _ font: CTFont, spacing: Int, inkTop: Double) -> Double {
            let blk = LabelRenderer.block(lines, font, spacing: spacing)
            let stepY = LabelRenderer.lineStep(font, spacing: spacing)
            let baseline0 = inkTop - blk.top
            for (i, text) in lines.enumerated() {
                draw(text, font, inkTop: baseline0 + Double(i) * stepY + LabelRenderer.metrics(text, font).top)
            }
            return inkTop + blk.height
        }

        /// Black and white only: every pixel darker than half becomes black, like the printer.
        func finished() -> CGImage {
            if let data = ctx.data {
                let p = data.assumingMemoryBound(to: UInt8.self)
                let bpr = ctx.bytesPerRow
                for y in 0..<h {
                    let row = y * bpr
                    for x in 0..<w { p[row + x] = p[row + x] < 128 ? 0 : 255 }
                }
            }
            return ctx.makeImage()!
        }
    }

    // MARK: the label

    /// The label as a black-and-white image, `size` = (width, height) in pixels at 300 dpi.
    public static func render(username: String, label lc: LabelConfig, item: String = "",
                              giveaway: Bool = false, footer footerOverride: String? = nil,
                              size: (width: Int, height: Int)? = nil,
                              now: Date = Date()) -> CGImage {
        let (w, h) = size ?? defaultSize
        let canvas = Canvas(width: w, height: h)

        let k = Double(min(w, h)) / 271          // 1.0 on the original 2.44" x 1.14" label
        func px(_ v: Int) -> Int {               // a measurement from the original layout
            k == 1 ? v : max(1, Int((Double(v) * k).rounded(.toNearestOrEven)))
        }
        let step = px(4), spacing = px(14), pad = px(16)
        let innerW = Double(w - 2 * pad)

        let name = lc.showAtSign ? "@" + username : username
        let footer = (footerOverride ?? lc.footerText)
            .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")

        var parts: [String] = []
        if giveaway {
            // The giveaway's own title (e.g. "FREE XBOX"), or GIVEAWAY if it has none.
            let g = item.trimmed.isEmpty ? "GIVEAWAY" : item.trimmed
            parts.append(shorten(g, 40))
        } else if !lc.secondLine.isEmpty {
            parts.append(lc.secondLine.replacingOccurrences(of: "{item}", with: item))
        } else if !item.isEmpty {
            parts.append(shorten(item, 40))
        }
        if lc.showTime { parts.append(timeString(now)) }
        let extra = parts.filter { !$0.trimmed.isEmpty }.joined(separator: "  ·  ")

        // Build the label from the bottom up; the name gets whatever height is left.
        var bottom = Double(h - pad)
        var footerInkTop = 0.0
        var middle: (text: String, size: Int)?
        if !footer.isEmpty {
            let (text, s) = fitLine(footer, bold: false, maxW: innerW, maxH: Double(px(32)),
                                    start: px(30), minimum: px(20), step: step)
            footerInkTop = canvas.drawCentered(text, font(bold: false, size: s), bottom: bottom)
            bottom = footerInkTop - Double(px(11))
        }
        if !extra.isEmpty {
            let (boxH, start) = footer.isEmpty ? (px(48), px(44)) : (px(40), px(38))
            let (text, s) = fitLine(extra, bold: giveaway, maxW: innerW, maxH: Double(boxH),
                                    start: start, minimum: px(18), step: step)
            if !footer.isEmpty {
                // Reserve room for it now; it's drawn after the name, centered in the gap
                // between the name and the bottom line.
                middle = (text, s)
                bottom -= metrics(text, font(bold: giveaway, size: s)).height + Double(px(10))
            } else {
                _ = canvas.drawCentered(text, font(bold: giveaway, size: s), bottom: Double(h - pad))
                bottom = Double(h - pad - px(60))
            }
        }
        let nameAreaH = bottom - Double(pad)

        let nameStart = max(px(200), 200)    // bigger labels can use much bigger letters
        let startSize = Int((Double(nameStart) * max(1, Double(max(w, h)) / 696))
            .rounded(.toNearestOrEven))
        var lines = [name]
        var nameSize = fit(name, bold: true, maxW: innerW, maxH: nameAreaH, start: startSize,
                           minimum: px(18), step: step)

        // Long names: if one line would be tiny, split into two bigger lines.
        let chars = Array(name)
        if nameSize < px(60) && chars.count > 12 {
            let mid = chars.count / 2
            let marks: Set<Character> = ["_", ".", "-"]
            var cuts = chars.indices.filter { marks.contains(chars[$0]) }
            if cuts.isEmpty { cuts = [mid] }
            var cut = cuts[0]
            for c in cuts where abs(c - mid) < abs(cut - mid) { cut = c }
            if marks.contains(chars[cut]) { cut += 1 }
            let two = [String(chars[..<cut]), String(chars[cut...])]
            let s2 = fitMulti(two, maxW: innerW, maxH: nameAreaH, start: startSize,
                              minimum: px(18), step: step, spacing: spacing)
            if Double(s2) > Double(nameSize) * 1.25 {
                lines = two
                nameSize = s2
            }
        }

        let nameFont = font(bold: true, size: nameSize)
        let blk = block(lines, nameFont, spacing: spacing)
        let nameTop = Double(pad) + floor((nameAreaH - blk.height) / 2)
        let nameInkBottom = canvas.drawBlock(lines, nameFont, spacing: spacing, inkTop: nameTop)

        if let m = middle {
            // Line 2 goes exactly halfway between the name and the bottom line.
            let f = font(bold: giveaway, size: m.size)
            let inkH = metrics(m.text, f).height
            let targetTop = nameInkBottom + (footerInkTop - nameInkBottom - inkH) / 2
            canvas.draw(m.text, f, inkTop: targetTop.rounded())
        }
        return canvas.finished()
    }
}
