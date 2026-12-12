import AppKit
import HammerSlipCore
import SwiftUI

/// The app's colors. The app follows the Mac's Light/Dark setting; text colors switch with it
/// and keep strong contrast on both.
enum Theme {
    static let startGreen = Color(red: 0x2e / 255, green: 0x7d / 255, blue: 0x32 / 255)
    static let stopRed = Color(red: 0xc6 / 255, green: 0x28 / 255, blue: 0x28 / 255)
    static let printBlue = Color(red: 0x15 / 255, green: 0x65 / 255, blue: 0xc0 / 255)

    static func hex(_ v: Int) -> Color {
        Color(red: Double((v >> 16) & 0xff) / 255, green: Double((v >> 8) & 0xff) / 255,
              blue: Double(v & 0xff) / 255)
    }

    static func nsHex(_ v: Int) -> NSColor {
        NSColor(srgbRed: CGFloat((v >> 16) & 0xff) / 255, green: CGFloat((v >> 8) & 0xff) / 255,
                blue: CGFloat(v & 0xff) / 255, alpha: 1)
    }

    /// One color in Light mode, another in Dark mode.
    static func adaptive(light: Int, dark: Int) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? nsHex(dark) : nsHex(light)
        })
    }

    static let ok = adaptive(light: 0x256b29, dark: 0x6cd47a)
    static let warn = adaptive(light: 0x8f5500, dark: 0xffb74d)
    static let bad = adaptive(light: 0xc62828, dark: 0xff6b6b)

    static func level(_ l: ConnLevel) -> Color {
        switch l {
        case .ok: return ok
        case .warn: return warn
        case .bad: return bad
        }
    }

    /// Color for the "Label" column of the sales list.
    static func rowStatus(_ s: String) -> Color {
        if s == "printed" { return ok }
        if s.hasPrefix("ERROR") || s.hasPrefix("✗") || s.hasPrefix("⚠") { return bad }
        if s.hasPrefix("waiting") || s == "printing…" { return warn }
        return .primary
    }
}

/// The big colored buttons (Start/Stop printing, Print selected).
struct ColorButtonStyle: ButtonStyle {
    let color: Color
    var fontSize: CGFloat = 15

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: fontSize, weight: .bold))
            .foregroundColor(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 7)
                .fill(color.opacity(configuration.isPressed ? 0.75 : 1)))
            .contentShape(Rectangle())
    }
}
