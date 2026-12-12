import Foundation

/// One label size the app can lay out and print.
///
/// Sizes are the ones Brother's QL-800 series driver offers (it names them short side x long
/// side in mm, e.g. "29x62mm"), plus the standard 4" x 6" shipping label for printers like the
/// Rollo. They're shown to people in inches.
public struct LabelSize: Hashable, Identifiable {
    public let key: String        // stored in settings, e.g. "29x62mm"
    public let shortMM: Double
    public let longMM: Double
    public let brother: Bool      // Brother die-cut label: can't print right to the edges

    public var id: String { key }
    public var shortIn: Double { shortMM / 25.4 }
    public var longIn: Double { longMM / 25.4 }

    /// How it's shown: long side x short side in inches, to the nearest tenth, e.g. 2.4" × 1.1".
    public var name: String {
        if let shown = LabelSizes.shownAs[key] { return shown }
        return "\(LabelSizes.fmt(longIn))\" × \(LabelSizes.fmt(shortIn))\""
    }

    /// Size of the label image in pixels at 300 dpi. Landscape (the default) puts the long
    /// side across, so text runs along the long side.
    public func pixels(portrait: Bool = false) -> (width: Int, height: Int) {
        let w: Int, h: Int
        if let p = LabelSizes.brotherPrintable[key] {
            w = p.0
            h = p.1
        } else {
            var longPx = longMM / 25.4 * Double(LabelSizes.dpi)
            var shortPx = shortMM / 25.4 * Double(LabelSizes.dpi)
            if brother {
                // Brother printers can't print the last ~3 mm at each edge of a die-cut
                // label; keep 3 mm clear on every side to be safe.
                longPx -= 72
                shortPx -= 72
            }
            w = Int(longPx + 0.5)
            h = Int(shortPx + 0.5)
        }
        return portrait ? (h, w) : (w, h)
    }

    /// The physical page (width, height) in mm, matching the image's orientation.
    public func pageMM(portrait: Bool = false) -> (Double, Double) {
        portrait ? (shortMM, longMM) : (longMM, shortMM)
    }
}

public enum LabelSizes {
    public static let dpi = 300
    public static let defaultKey = "29x62mm"   // 2.44" × 1.14" (Brother DK-1209)

    static let brotherDims: [(Int, Int)] = [(12, 12), (23, 23), (29, 52), (29, 62), (29, 90),
                                            (38, 90), (39, 48), (58, 58), (60, 86), (62, 100)]

    // Names chosen by hand instead of the rounded measurements (display only).
    static let shownAs: [String: String] = [
        "23x23mm": "1\" × 1\"",
        "29x52mm": "2\" × 1\"",
        "29x90mm": "1.1\" × 3.5\"",
        "39x48mm": "2\" × 1.5\"",
        "58x58mm": "2.25\" × 2\"",
        "60x86mm": "3\" × 2\"",
        "62x100mm": "2.4\" × 3.9\"",
    ]

    // Sizes no longer listed; settings saved with them use this size instead.
    static let replaced = ["24x24mm": "23x23mm"]

    // Brother's published printable dots (long side, short side) for these die-cut labels.
    static let brotherPrintable: [String: (Int, Int)] = [
        "29x62mm": (696, 271), "29x90mm": (991, 306), "38x90mm": (991, 413),
        "62x100mm": (1109, 696), "17x54mm": (566, 165), "17x87mm": (956, 165),
    ]

    /// Every size, smallest first by the numbers shown (then the second number).
    public static let all: [LabelSize] = {
        var sizes = brotherDims.map {
            LabelSize(key: "\($0.0)x\($0.1)mm", shortMM: Double($0.0), longMM: Double($0.1),
                      brother: true)
        }
        sizes.append(LabelSize(key: "4x6in", shortMM: 101.6, longMM: 152.4, brother: false))
        return sizes.sorted { numbers(in: $0.name).lexicographicallyPrecedes(numbers(in: $1.name)) }
    }()

    public static func get(_ key: String) -> LabelSize {
        let k = replaced[key] ?? key
        return all.first { $0.key == k } ?? all.first { $0.key == defaultKey }!
    }

    /// Inches to the nearest tenth (.05 and up rounds up), without a trailing .0:
    /// 2.44 -> 2.4, 1.46 -> 1.5, 6 -> 6.
    static func fmt(_ x: Double) -> String {
        var d = Decimal(string: String(format: "%.6f", x)) ?? Decimal(x)
        var r = Decimal()
        NSDecimalRound(&r, &d, 1, .plain)
        var s = NSDecimalNumber(decimal: r).stringValue
        if s.contains(".") {
            while s.hasSuffix("0") { s.removeLast() }
            if s.hasSuffix(".") { s.removeLast() }
        }
        return s
    }

    /// Find this label size in a Mac printer driver's list of paper sizes. Matches names
    /// written in mm ("29x62mm", "62x29"), inches ("4x6", "4.00x6.00in") or points
    /// ("w288h432"). Nil if the driver doesn't list it.
    public static func driverName(for size: LabelSize, in driverSizes: [String]) -> String? {
        func r(_ v: Double, _ places: Int) -> Double {
            let f = pow(10.0, Double(places))
            return (v * f).rounded() / f
        }
        let wantSets: [Set<Double>] = [
            [r(size.shortMM, 1), r(size.longMM, 1)],
            [r(size.shortIn, 2), r(size.longIn, 2)],
            [r(size.shortIn * 72, 0), r(size.longIn * 72, 0)],
        ]
        var matches: [String] = []
        for name in driverSizes {
            if name.lowercased().hasPrefix("custom") { continue }
            let nums = numbers(in: name)
            if nums.count != 2 { continue }
            let forms: [Set<Double>] = [Set(nums.map { r($0, 1) }), Set(nums.map { r($0, 2) }),
                                        Set(nums.map { r($0, 0) })]
            if wantSets.contains(where: { ws in forms.contains(ws) }) { matches.append(name) }
        }
        return matches.min { $0.count < $1.count }
    }

    /// CUPS name for a size the driver doesn't list, e.g. "Custom.4x6in".
    public static func customMedia(_ size: LabelSize) -> String {
        "Custom.\(fmt(size.shortIn))x\(fmt(size.longIn))in"
    }
}
