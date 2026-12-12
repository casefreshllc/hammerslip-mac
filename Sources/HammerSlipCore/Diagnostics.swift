import Foundation

/// Saves a diagnostics file (a .zip) to send when something isn't working:
///   info.txt           app version, macOS, printers, the Whatnot connection's status (never
///                      its token), label settings
///   events.txt         recent messages (Whatnot line, status bar, sales list, payments)
///   config.json        the app's settings
///   printing_log.txt   what was sent to the printer (the most recent part)
///   printer_options    the printer driver's options
/// Buyer usernames are only included (the sales log) if asked for.
public enum Diagnostics {
    public struct Input {
        public var info: [String]
        public var events: [(Date, String)]
        public var buyers: Set<String>
        public var config: Data
        public var printerName: String
        public var includeSales: Bool
        public init(info: [String], events: [(Date, String)], buyers: Set<String>, config: Data,
                    printerName: String, includeSales: Bool) {
            self.info = info
            self.events = events
            self.buyers = buyers
            self.config = config
            self.printerName = printerName
            self.includeSales = includeSales
        }
    }

    /// Replace every buyer username with [buyer].
    public static func hideBuyers(_ text: String, _ names: Set<String>) -> String {
        var out = text
        for name in names.filter({ !$0.isEmpty && $0 != "?" }).sorted(by: { $0.count > $1.count }) {
            let pattern = #"(?<![\w.])"# + NSRegularExpression.escapedPattern(for: name) + #"(?!\w)"#
            guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            out = re.stringByReplacingMatches(in: out, range: NSRange(location: 0, length: (out as NSString).length),
                                              withTemplate: "[buyer]")
        }
        return out
    }

    static func tail(_ url: URL, maxBytes: Int = 300_000) -> String? {
        guard let d = try? Data(contentsOf: url) else { return nil }
        return String(decoding: d.suffix(maxBytes), as: UTF8.self)
    }

    /// Write the diagnostics .zip and return where it is.
    public static func save(_ input: Input, folder: URL = AppInfo.diagnosticsDir) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd_HHmmss"
        let name = "diagnostics_\(f.string(from: Date()))"
        let work = fm.temporaryDirectory.appendingPathComponent("hs_diag_\(UUID().uuidString)")
        let dir = work.appendingPathComponent(name)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }

        func write(_ file: String, _ text: String) throws {
            try Data(text.utf8).write(to: dir.appendingPathComponent(file))
        }
        try write("info.txt", input.info.joined(separator: "\n") + "\n")
        f.dateFormat = "HH:mm:ss"
        var events = input.events.map { "\(f.string(from: $0.0))  \($0.1)" }.joined(separator: "\n") + "\n"
        if !input.includeSales { events = hideBuyers(events, input.buyers) }
        try write("events.txt", events)
        try input.config.write(to: dir.appendingPathComponent("config.json"))
        if var log = tail(AppInfo.printLogURL) {
            if !input.includeSales {
                log = hideBuyers(log, input.buyers)
                if let re = try? NSRegularExpression(pattern: #"((?:HammerSlip|Whatnot) - )\S+"#) {
                    log = re.stringByReplacingMatches(in: log, range: NSRange(location: 0, length: (log as NSString).length),
                                                      withTemplate: "$1[buyer]")
                }
            }
            try write("printing_log.txt", log)
        }
        if !input.printerName.isEmpty {
            try? write("printer_options.txt", CUPS.run("/usr/bin/lpoptions", ["-p", input.printerName, "-l"], timeout: 8).out)
        }
        if input.includeSales, fm.fileExists(atPath: AppInfo.salesLogURL.path) {
            try? fm.copyItem(at: AppInfo.salesLogURL, to: dir.appendingPathComponent("sales_log.csv"))
        }
        let zip = folder.appendingPathComponent(name + ".zip")
        let r = CUPS.run("/usr/bin/ditto", ["-c", "-k", "--sequesterRsrc", "--keepParent", dir.path, zip.path], timeout: 60)
        if r.code != 0 { throw AppError(r.err.trimmed.isEmpty ? "couldn't make the .zip" : r.err.trimmed) }
        return zip
    }
}
