import AppKit
import HammerSlipCore
import SwiftUI

/// The Printer Settings window: label size, orientation, flip, a live preview, and the
/// printer driver's own options. Settings are saved per printer.
struct PrinterSettingsView: View {
    @EnvironmentObject var m: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var sizeIndex = 0
    @State private var portrait = false
    @State private var flip = false
    @State private var options: [String: String] = [:]
    @State private var driver: [DriverOption] = []
    @State private var loaded = false

    // Friendlier names for options Brother's (and other) Mac drivers offer. Anything not
    // listed is still shown, under the driver's own name.
    static let friendly: [String: (String, [String: String])] = [
        "cupsPrintQuality": ("Print quality", ["Normal": "Normal", "High": "High (slower)", "Draft": "Draft"]),
        "CutMedia": ("Cutting", ["None": "Don't cut", "EndOfPage": "Cut after each label",
                                 "EndOfJob": "Cut after the last label of a print job"]),
        "MediaType": ("Label type", ["labels": "Die-cut labels", "roll": "Continuous roll", "any": "Automatic"]),
        "ColorModel": ("Color", ["Gray": "Black & white", "RGB": "Color", "CMYK": "Color"]),
        "Resolution": ("Resolution", [:]),
    ]
    static let hidden: Set<String> = ["pagesize", "media", "pageregion"]   // size has its own box

    private var shown: [DriverOption] {
        driver.filter { !Self.hidden.contains($0.key.lowercased()) && $0.choices.count > 1 }
    }

    private var size: LabelSize { LabelSizes.all[min(max(sizeIndex, 0), LabelSizes.all.count - 1)] }

    /// The settings as chosen in the window (not yet saved).
    var current: PrinterSettings {
        var opts: [String: String] = [:]
        for o in shown { opts[o.key] = options[o.key] ?? o.defaultChoice }
        return PrinterSettings(labelSize: size.key, orientation: portrait ? "portrait" : "landscape",
                               flip: flip, driverOptions: opts)
    }

    private var note: String {
        if size.key == "4x6in" && m.printerName.uppercased().contains("QL") {
            return "Brother QL printers can't print 4\" × 6\" (max width 2.4\"). Use it with a 4\" printer like a Rollo."
        }
        if !m.printerName.isEmpty, let paper = CUPS.paperSizes(driver),
           LabelSizes.driverName(for: size, in: paper) == nil {
            return "This printer doesn't list this size; it will be sent as a custom size."
        }
        return ""
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 16) {
                    GridRow {
                        Text("Printer:").bold()
                        Text(m.printerName.isEmpty ? "(no printer selected)" : m.printerName)
                    }
                    GridRow {
                        Text("Label size:").bold()
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Picker("", selection: $sizeIndex) {
                                ForEach(LabelSizes.all.indices, id: \.self) { i in
                                    Text(LabelSizes.all[i].name).tag(i)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 150)
                            Text(note)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: 320, alignment: .leading)
                        }
                    }
                    GridRow(alignment: .top) {
                        Text("Orientation:").bold()
                        VStack(alignment: .leading, spacing: 6) {
                            Picker("", selection: $portrait) {
                                Text("Landscape: text runs along the long side").tag(false)
                                Text("Portrait: text runs along the short side").tag(true)
                            }
                            .pickerStyle(.radioGroup)
                            .labelsHidden()
                            Toggle("Flip upside down (rotate 180°)", isOn: $flip).toggleStyle(.checkbox)
                        }
                    }
                    GridRow(alignment: .top) {
                        Text("Preview:").bold()
                        preview
                    }
                    if !shown.isEmpty {
                        GridRow(alignment: .top) {
                            Text("Printer options:").bold()
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(shown) { o in
                                    HStack {
                                        Text(title(o) + ":").frame(width: 120, alignment: .leading)
                                        Picker("", selection: binding(o)) {
                                            ForEach(o.choices, id: \.self) { c in Text(choiceName(o, c)).tag(c) }
                                        }
                                        .labelsHidden()
                                        .frame(width: 290)
                                    }
                                }
                            }
                        }
                    } else if loaded && !m.printerName.isEmpty {
                        GridRow {
                            Text("")
                            Text("This printer's driver didn't list any options.").foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            HStack {
                Button("Test print") { m.testPrint(settings: current) }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    m.saveSettings(current)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(14)
        }
        .frame(minWidth: 640, idealWidth: 680, minHeight: 460, idealHeight: 620)
        .onAppear(perform: load)
    }

    private var preview: some View {
        let img = LabelRenderer.render(username: "buyer_username", label: m.cfg.label, item: "Item name goes here",
                                       footer: m.cfg.label.footerText, size: current.pixels)
        let shownImg = current.flip ? ImageTools.rotated180(img) : img
        return ZStack {
            Color(white: 110.0 / 255)
            Image(nsImage: NSImage(cgImage: shownImg, size: NSSize(width: shownImg.width, height: shownImg.height)))
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(maxWidth: 336, maxHeight: 206)
        }
        .frame(width: 360, height: 230)
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private func title(_ o: DriverOption) -> String { Self.friendly[o.key]?.0 ?? o.label }

    private func choiceName(_ o: DriverOption, _ c: String) -> String { Self.friendly[o.key]?.1[c] ?? c }

    private func binding(_ o: DriverOption) -> Binding<String> {
        Binding(get: { options[o.key] ?? o.defaultChoice }, set: { options[o.key] = $0 })
    }

    private func load() {
        if loaded { return }
        let st = m.cfg.settings(for: m.printerName)
        sizeIndex = LabelSizes.all.firstIndex(of: st.size) ?? 0
        portrait = st.portrait
        flip = st.flip
        let d = CUPS.driverOptions(m.printerName)
        driver = d
        let visible = d.filter { !Self.hidden.contains($0.key.lowercased()) && $0.choices.count > 1 }
        for o in visible {
            let saved = st.driverOptions[o.key]
            options[o.key] = (saved != nil && o.choices.contains(saved!)) ? saved! : o.defaultChoice
        }
        loaded = true
        m.selfTestNotes["settings_window_options"] = visible.map(\.key)
    }
}
