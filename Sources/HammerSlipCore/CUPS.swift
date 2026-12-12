import CoreGraphics
import Foundation

/// One setting the Mac printer driver offers (the same list the ⌘P dialog shows).
public struct DriverOption: Identifiable, Equatable {
    public let key: String
    public let label: String
    public let choices: [String]
    public let defaultChoice: String
    public var id: String { key }
}

/// Printing through the Mac's printing system (CUPS) with the printer's own macOS driver.
/// The label is sent as a PDF page exactly the label's size, and the matching paper size is
/// picked from the driver's list.
public enum CUPS {
    public struct Result { public let code: Int32; public let out: String; public let err: String }

    /// Run a command-line tool with English messages, so its output reads the same on any
    /// Mac language setting.
    public static func run(_ tool: String, _ args: [String], timeout: TimeInterval = 15) -> Result {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        var env = ProcessInfo.processInfo.environment
        env["LC_ALL"] = "C"
        env["LANG"] = "C"
        p.environment = env
        let outPipe = Pipe(), errPipe = Pipe()
        p.standardOutput = outPipe
        p.standardError = errPipe
        p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch {
            return Result(code: -1, out: "", err: "\(tool) couldn't start: \(error.localizedDescription)")
        }
        let box = OutputBox()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async {
            box.set(out: outPipe.fileHandleForReading.readDataToEndOfFile())
            group.leave()
        }
        group.enter()
        DispatchQueue.global().async {
            box.set(err: errPipe.fileHandleForReading.readDataToEndOfFile())
            group.leave()
        }
        if group.wait(timeout: .now() + timeout) == .timedOut {
            p.terminate()
            return Result(code: -2, out: "", err: "\((tool as NSString).lastPathComponent) didn't answer in time")
        }
        p.waitUntilExit()
        return Result(code: p.terminationStatus, out: box.outText, err: box.errText)
    }

    final class OutputBox {
        private let lock = NSLock()
        private var out = Data(), err = Data()
        func set(out d: Data) { lock.lock(); out = d; lock.unlock() }
        func set(err d: Data) { lock.lock(); err = d; lock.unlock() }
        var outText: String { lock.lock(); defer { lock.unlock() }; return String(decoding: out, as: UTF8.self) }
        var errText: String { lock.lock(); defer { lock.unlock() }; return String(decoding: err, as: UTF8.self) }
    }

    public static func log(_ text: String) {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let line = "\(f.string(from: Date()))  \(text)\n"
        let url = AppInfo.printLogURL
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile()
            h.write(Data(line.utf8))
            try? h.close()
        } else {
            try? Data(line.utf8).write(to: url)
        }
    }

    /// Printers already added on this Mac (System Settings → Printers & Scanners). Uses
    /// "lpstat -p", which only asks the Mac's own print system ("lpstat -e" would also search
    /// the network, which makes macOS ask for Local Network permission).
    public static func listPrinters() -> [String] {
        let r = run("/usr/bin/lpstat", ["-p"], timeout: 8)
        return r.out.split(whereSeparator: \.isNewline).compactMap { line in
            let parts = line.split(separator: " ")
            return line.hasPrefix("printer ") && parts.count > 1 ? String(parts[1]) : nil
        }
    }

    /// The saved printer if it's installed, else the first one whose name says QL-810.
    public static func findPrinter(preferred: String, among names: [String]) -> String? {
        if names.contains(preferred) { return preferred }
        return names.first { n in
            String(n.uppercased().filter { $0.isLetter || $0.isNumber }).contains("QL810")
        }
    }

    public static func driverOptions(_ printer: String) -> [DriverOption] {
        if printer.isEmpty { return [] }
        return parseDriverOptions(run("/usr/bin/lpoptions", ["-p", printer, "-l"], timeout: 8).out)
    }

    /// Reads `lpoptions -l` output, e.g. "CutMedia/Cut Media: None *EndOfPage EndOfJob".
    public static func parseDriverOptions(_ text: String) -> [DriverOption] {
        var opts: [DriverOption] = []
        for line in text.split(whereSeparator: \.isNewline) {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let head = line[..<colon], rest = line[line.index(after: colon)...]
            let hp = head.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
            let key = String(hp[0]).trimmed
            let rawLabel = hp.count > 1 ? String(hp[1]) : ""
            var choices: [String] = [], def: String?
            for c0 in rest.split(whereSeparator: { $0.isWhitespace }) {
                var c = String(c0)
                if c.hasPrefix("*") {
                    c.removeFirst()
                    def = c
                }
                choices.append(c)
            }
            if !key.isEmpty && !choices.isEmpty {
                opts.append(DriverOption(key: key, label: (rawLabel.isEmpty ? key : rawLabel).trimmed,
                                         choices: choices, defaultChoice: def ?? choices[0]))
            }
        }
        return opts
    }

    public static func paperSizes(_ options: [DriverOption]) -> [String]? {
        options.first { ["pagesize", "media"].contains($0.key.lowercased()) }?.choices
    }

    /// The page (width, height) in mm a driver paper-size name stands for, e.g.
    /// "29x62mm" -> (29, 62), "Custom.4x6in" -> (101.6, 152.4), "w288h432" -> (101.6, 152.4).
    public static func mediaPageMM(_ media: String) -> (Double, Double)? {
        if media.isEmpty { return nil }
        var name = media
        if media.lowercased().hasPrefix("custom."), let dot = media.firstIndex(of: ".") {
            name = String(media[media.index(after: dot)...])
        }
        if let g = fullMatch(#"\s*w(\d+(?:\.\d+)?)h(\d+(?:\.\d+)?)\s*"#, name),
           let a = Double(g[0] ?? ""), let b = Double(g[1] ?? "") {
            return (a * 25.4 / 72, b * 25.4 / 72)           // PostScript points
        }
        guard let g = fullMatch(#"\s*(\d+(?:\.\d+)?)\s*x\s*(\d+(?:\.\d+)?)\s*(mm|in|cm)?.*"#, name),
              let a = Double(g[0] ?? ""), let b = Double(g[1] ?? "") else { return nil }
        var unit = (g[2] ?? "").lowercased()
        if unit.isEmpty { unit = max(a, b) <= 20 ? "in" : "mm" }   // "4x6" is inches
        let factors: [String: Double] = ["mm": 1, "cm": 10, "in": 25.4]
        let k: Double = factors[unit] ?? 1
        return (a * k, b * k)
    }

    /// Print the label on `printer` with these settings. Throws with the printing system's
    /// message if it refuses the job.
    public static func printLabel(_ image: CGImage, printer: String, jobName: String,
                                  settings st: PrinterSettings) throws {
        let size = st.size
        let driver = driverOptions(printer)
        var media = LabelSizes.driverName(for: size, in: paperSizes(driver) ?? [])
        var extra: [String] = []
        if media == nil {
            // The driver doesn't list this size (e.g. 4" x 6" on a Brother): send it as a
            // custom size and let it fit.
            media = LabelSizes.customMedia(size)
            extra = ["-o", "fit-to-page"]
        }
        let mediaName = media!
        // Make the page the same shape as the driver's page for this size, and turn the label
        // to match (Brother's driver won't turn a wide page to fit a tall label by itself).
        let page = mediaPageMM(mediaName) ?? size.pageMM(portrait: st.portrait)
        var img = image
        let turned = (img.width > img.height) != (page.0 > page.1) && page.0 != page.1
        if turned { img = ImageTools.rotated90(img) }
        let pdf = try ImageTools.labelPDF(img, pageMM: page)
        defer { try? FileManager.default.removeItem(at: pdf) }

        var args = ["-d", printer, "-t", jobName, "-o", "media=\(mediaName)"] + extra
        let known = Set(driver.map(\.key))
        for (key, value) in st.driverOptions.sorted(by: { $0.key < $1.key })
        where known.contains(key) && !["pagesize", "media"].contains(key.lowercased()) {
            args += ["-o", "\(key)=\(value)"]
        }
        args.append(pdf.path)
        let r = run("/usr/bin/lp", args)
        log(String(format: "page %.1fx%.1fmm, label image %dx%d", page.0, page.1, img.width, img.height)
            + (turned ? " (turned 90°)" : "") + "; lp " + args.joined(separator: " ")
            + "  ->  exit \(r.code)  \(r.out.trimmed) \(r.err.trimmed)")
        if r.code != 0 {
            throw AppError(r.err.trimmed.isEmpty ? "lp failed (\(r.code))" : r.err.trimmed)
        }
    }
}
