import HammerSlipCore
import SwiftUI

struct MainView: View {
    @EnvironmentObject var m: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            topSection
            controls
            rulesRow
            footerRow
            printBar
            salesTable
            bottomBar
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 6)
        .safeAreaInset(edge: .bottom, spacing: 0) { statusBar }
        .onAppear { m.start() }
        .onChange(of: m.chatRequest) { _ in openWindow(id: "chat") }
        .sheet(isPresented: $m.showWhatnot) { WhatnotConnectView().environmentObject(m) }
        .sheet(isPresented: $m.showPrinterSettings) { PrinterSettingsView().environmentObject(m) }
        .sheet(isPresented: $m.showManualPrint) { ManualPrintView().environmentObject(m) }
        .sheet(isPresented: Binding(get: { m.updatingText != nil }, set: { _ in })) {
            UpdatingView(text: m.updatingText ?? "")
        }
        .alert(m.alert?.title ?? "", isPresented: Binding(get: { m.alert != nil },
                                                           set: { if !$0 { m.alert = nil } }),
               presenting: m.alert) { a in
            if a.buttons.isEmpty { Button("OK") {} }
            if a.buttons.count > 0 { Button(a.buttons[0].title, role: a.buttons[0].role) { a.buttons[0].action() } }
            if a.buttons.count > 1 { Button(a.buttons[1].title, role: a.buttons[1].role) { a.buttons[1].action() } }
            if a.buttons.count > 2 { Button(a.buttons[2].title, role: a.buttons[2].role) { a.buttons[2].action() } }
        } message: { a in
            Text(a.message)
        }
    }

    // MARK: Whatnot line and printer

    private var topSection: some View {
        Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 8) {
            GridRow {
                Text("Whatnot:")
                Text(m.connText)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(Theme.level(m.connLevel))
                    .lineLimit(2)
                    .gridCellColumns(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            GridRow {
                Text("Printer:")
                Picker("", selection: Binding(get: { m.printerName }, set: { m.choosePrinter($0) })) {
                    if m.printers.isEmpty { Text("(no printers found)").tag("") }
                    ForEach(m.printers, id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden()
                .frame(maxWidth: .infinity)
                Button("Refresh") { m.refreshPrinters() }
                Button("Printer Settings…") { m.openPrinterSettings() }
            }
        }
    }

    // MARK: start/stop and test buttons

    private var controls: some View {
        HStack(spacing: 10) {
            Button(m.armed ? "■  Stop printing" : "▶  Start printing sales") { m.setArmed(!m.armed) }
                .buttonStyle(ColorButtonStyle(color: m.armed ? Theme.stopRed : Theme.startGreen, fontSize: 16))
                .frame(minWidth: 230, alignment: .leading)
            Button("Test print") { m.testPrint() }
            Button("Print a name…") { m.showManualPrint = true }
            Button { openWindow(id: "chat") } label: {
                Label("Pop out chat", systemImage: "bubble.left.and.bubble.right")
            }
            .help("Open your Whatnot show's chat in its own window (⇧⌘C)")
            Toggle("Don't print (save image only)", isOn: $m.cfg.dryRun)
                .toggleStyle(.checkbox)
                .padding(.leading, 12)
            Spacer()
        }
    }

    private var rulesRow: some View {
        HStack(spacing: 8) {
            Text("Label rules:").bold()
            Toggle("Print Every Sale", isOn: $m.cfg.printEverySale).toggleStyle(.checkbox)
            Text("(off = one label per buyer per session)").foregroundStyle(.secondary)
            Text("Giveaways:").bold().padding(.leading, 18)
            Picker("", selection: $m.cfg.giveaways) {
                ForEach(GiveawayMode.allCases) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            .frame(width: 180)
            Spacer()
        }
    }

    private var footerRow: some View {
        HStack(spacing: 8) {
            Text("Bottom line on labels:").bold()
            TextField("", text: $m.cfg.label.footerText)
                .textFieldStyle(.roundedBorder)
                .frame(width: 320)
            Text("(e.g. your channel name. Leave empty for none.)").foregroundStyle(.secondary)
            Spacer()
        }
    }

    // MARK: sales list

    private var printBar: some View {
        HStack(spacing: 10) {
            Button("🖨  Print selected") { m.printRows(m.selection) }
                .buttonStyle(ColorButtonStyle(color: Theme.printBlue, fontSize: 14))
            Text("Double-click a sale to print it. ⌘-click or Shift-click to pick several.")
                .foregroundStyle(.secondary)
        }
        .padding(.top, 4)
    }

    private var salesTable: some View {
        Table(m.rows, selection: $m.selection) {
            TableColumn("Time", value: \.time).width(min: 70, ideal: 85, max: 110)
            TableColumn("Buyer", value: \.user).width(min: 90, ideal: 160)
            TableColumn("Label") { r in
                Text(r.status).foregroundColor(Theme.rowStatus(r.status))
            }
            .width(min: 110, ideal: 160)
            TableColumn("Item", value: \.item).width(min: 150, ideal: 420)
            TableColumn("Price", value: \.price).width(min: 60, ideal: 90, max: 130)
        }
        .contextMenu(forSelectionType: UUID.self) { ids in
            Button(ids.count > 1 ? "Print \(ids.count) labels" : "Print label") { m.printRows(ids) }
        } primaryAction: { ids in
            m.printRows(ids)
        }
    }

    private var bottomBar: some View {
        HStack(spacing: 8) {
            Button("Open files folder") { m.openFilesFolder() }
            Button("Save diagnostics…") { m.askSaveDiagnostics() }
            Button(m.updateTitle) { m.checkUpdates(manual: true) }.disabled(m.checkingUpdates)
            Button("Whatnot API…") { m.showWhatnot = true }
            Spacer()
            Text("Labels this session: \(m.count)")
        }
    }

    private var statusBar: some View {
        VStack(spacing: 0) {
            Divider()
            Text(m.status)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(.bar)
        }
    }
}

struct ManualPrintView: View {
    @EnvironmentObject var m: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Print a name").font(.headline)
            Text("Buyer username:")
            TextField("", text: $name)
                .textFieldStyle(.roundedBorder)
                .frame(width: 300)
                .onSubmit(printIt)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Print", action: printIt).keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
    }

    private func printIt() {
        m.manualPrint(name)
        dismiss()
    }
}

struct UpdatingView: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(text)
            ProgressView().progressViewStyle(.linear)
        }
        .padding(22)
        .frame(width: 360)
        .interactiveDismissDisabled()
    }
}
