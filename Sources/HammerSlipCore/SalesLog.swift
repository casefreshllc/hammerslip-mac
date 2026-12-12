import Foundation

/// sales_log.csv: every row of the sales list, as it happens. Each time the app opens it
/// starts a fresh log; the previous one moves to the "Sales Logs" folder.
public enum SalesLog {
    static let header = ["timestamp", "username", "status", "item", "price", "order"]

    static func stamp(_ d: Date, _ format: String) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = format
        return f.string(from: d)
    }

    static func field(_ s: String) -> String {
        if s.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }) {
            return "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return s
    }

    static func line(_ fields: [String]) -> String { fields.map(field).joined(separator: ",") + "\r\n" }

    public static func append(user: String, status: String, item: String, price: String,
                              source: String, at date: Date = Date(), url: URL = AppInfo.salesLogURL) {
        var text = ""
        if !FileManager.default.fileExists(atPath: url.path) { text += line(header) }
        text += line([stamp(date, "yyyy-MM-dd'T'HH:mm:ss"), user, status, item, price, source])
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile()
            h.write(Data(text.utf8))
            try? h.close()
        } else {
            try? Data(text.utf8).write(to: url)
        }
    }

    /// Start a fresh sales_log.csv: the previous one (if it has any sales) moves to
    /// "Sales Logs", named after when its first sale happened.
    public static func retireOld(url: URL = AppInfo.salesLogURL, oldLogs: URL = AppInfo.oldLogsDir) {
        let fm = FileManager.default
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        let lines = text.split(whereSeparator: \.isNewline)
        if lines.count <= 1 {
            try? fm.removeItem(at: url)          // header only, nothing worth keeping
            return
        }
        var when: Date?
        if let first = lines[1].split(separator: ",").first {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
            when = f.date(from: String(first))
        }
        if when == nil {
            when = (try? fm.attributesOfItem(atPath: url.path)[.modificationDate]) as? Date
        }
        try? fm.createDirectory(at: oldLogs, withIntermediateDirectories: true)
        let base = "sales_log_" + stamp(when ?? Date(), "yyyy-MM-dd_HHmm")
        var dest = oldLogs.appendingPathComponent(base + ".csv")
        var n = 2
        while fm.fileExists(atPath: dest.path) {
            dest = oldLogs.appendingPathComponent("\(base)_\(n).csv")
            n += 1
        }
        try? fm.moveItem(at: url, to: dest)
    }
}
