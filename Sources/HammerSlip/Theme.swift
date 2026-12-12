import HammerSlipCore
import SwiftUI

/// The app's colors. Text colors keep strong contrast on both light and dark backgrounds.
enum Theme {
    static let startGreen = Color(red: 0x2e / 255, green: 0x7d / 255, blue: 0x32 / 255)
    static let stopRed = Color(red: 0xc6 / 255, green: 0x28 / 255, blue: 0x28 / 255)
    static let printBlue = Color(red: 0x15 / 255, green: 0x65 / 255, blue: 0xc0 / 255)

    static func hex(_ v: Int) -> Color {
        Color(red: Double((v >> 16) & 0xff) / 255, green: Double((v >> 8) & 0xff) / 255,
              blue: Double(v & 0xff) / 255)
    }

    static func level(_ l: ConnLevel, dark: Bool) -> Color {
        switch l {
        case .ok: return hex(dark ? 0x6cd47a : 0x256b29)
        case .warn: return hex(dark ? 0xffb74d : 0x8f5500)
        case .bad: return hex(dark ? 0xff6b6b : 0xc62828)
        }
    }

    /// Color for the "Label" column of the sales list.
    static func rowStatus(_ s: String, dark: Bool) -> Color {
        if s == "printed" { return level(.ok, dark: dark) }
        if s.hasPrefix("ERROR") || s.hasPrefix("✗") || s.hasPrefix("⚠") { return level(.bad, dark: dark) }
        if s.hasPrefix("waiting") || s == "printing…" { return level(.warn, dark: dark) }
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
