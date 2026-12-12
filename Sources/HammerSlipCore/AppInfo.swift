import Foundation

/// The app's name, version and where it keeps its files.
///
/// While the Swift version is being tested it keeps its files apart from the Python Mac
/// version, so both can be installed side by side:
///   Documents/HammerSlip Swift                          settings, sales logs, label images
///   ~/Library/Application Support/HammerSlip Swift      the Whatnot token
public enum AppInfo {
    public static let name = "HammerSlip"
    public static let folderName = "HammerSlip Swift"
    /// Releases (and latest.json for "Check for updates") live on this repository.
    public static let updatesRepo = "casefreshllc/hammerslip-mac"

    public static var version: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
            ?? "0.0.0"
    }

    /// True when running as the built .app (not from the unit tests).
    public static var isPackaged: Bool { Bundle.main.bundleURL.pathExtension == "app" }

    static func env(_ key: String) -> String? {
        let v = ProcessInfo.processInfo.environment[key]
        return (v?.isEmpty ?? true) ? nil : v
    }

    public static let dataDir: URL = {
        let url: URL
        if let d = env("HAMMERSLIP_DATA_DIR") {
            url = URL(fileURLWithPath: d)
        } else {
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
                ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents")
            url = docs.appendingPathComponent(folderName)
        }
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    /// Where the Whatnot token is kept: not in Documents, so it's never shared by accident in
    /// a diagnostics file or a copied folder.
    public static let settingsDir: URL = {
        if let d = env("HAMMERSLIP_SETTINGS_DIR") { return URL(fileURLWithPath: d) }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support")
            .appendingPathComponent(folderName)
    }()

    /// The Python Mac version's settings folder (only read, to offer its saved token).
    public static var pythonSettingsDir: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/HammerSlip")
    }

    public static var configURL: URL { dataDir.appendingPathComponent("config.json") }
    public static var salesLogURL: URL { dataDir.appendingPathComponent("sales_log.csv") }
    public static var oldLogsDir: URL { dataDir.appendingPathComponent("Sales Logs") }
    public static var labelsDir: URL { dataDir.appendingPathComponent("printed_labels") }
    public static var printLogURL: URL { dataDir.appendingPathComponent("printing_log.txt") }
    public static var diagnosticsDir: URL { dataDir.appendingPathComponent("Diagnostics") }
}

/// An error with a message meant for people.
public struct AppError: LocalizedError, CustomStringConvertible {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
    public var description: String { message }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Python's str.rstrip(): drop whitespace at the end.
    var rstripped: String {
        var s = Substring(self)
        while let last = s.last, last.isWhitespace { s.removeLast() }
        return String(s)
    }
}

/// Numbers written in a name, e.g. "2.4\" × 1.1\"" -> [2.4, 1.1].
func numbers(in text: String) -> [Double] {
    let re = try! NSRegularExpression(pattern: #"\d+(?:\.\d+)?"#)
    let ns = text as NSString
    return re.matches(in: text, range: NSRange(location: 0, length: ns.length))
        .compactMap { Double(ns.substring(with: $0.range)) }
}

/// The capture groups if `pattern` matches the whole of `text` (nil for a group that didn't
/// take part), or nil if it doesn't match.
func fullMatch(_ pattern: String, _ text: String, caseInsensitive: Bool = true) -> [String?]? {
    guard let re = try? NSRegularExpression(pattern: "^(?:" + pattern + ")$",
                                            options: caseInsensitive ? [.caseInsensitive] : [])
    else { return nil }
    let ns = text as NSString
    guard let m = re.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else {
        return nil
    }
    return (1..<m.numberOfRanges).map { i in
        let r = m.range(at: i)
        return r.location == NSNotFound ? nil : ns.substring(with: r)
    }
}
