import Foundation

/// What goes on the label besides the buyer's name.
public struct LabelConfig: Codable, Equatable {
    public var showAtSign = true
    public var secondLine = ""        // template, e.g. "{item}"; empty = the item name
    public var showTime = false
    public var footerText = ""        // "Bottom line on labels"

    public init() {}

    enum CodingKeys: String, CodingKey {
        case showAtSign = "show_at_sign", secondLine = "second_line", showTime = "show_time",
             footerText = "footer_text"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        showAtSign = (try? c.decodeIfPresent(Bool.self, forKey: .showAtSign)) ?? true
        secondLine = (try? c.decodeIfPresent(String.self, forKey: .secondLine)) ?? ""
        showTime = (try? c.decodeIfPresent(Bool.self, forKey: .showTime)) ?? false
        footerText = (try? c.decodeIfPresent(String.self, forKey: .footerText)) ?? ""
    }
}

/// Settings kept for each printer (Printer Settings window).
public struct PrinterSettings: Codable, Equatable {
    public var labelSize = LabelSizes.defaultKey
    public var orientation = "landscape"      // or "portrait"
    public var flip = false                   // rotate 180°
    public var driverOptions: [String: String] = [:]

    public init() {}

    public init(labelSize: String, orientation: String = "landscape", flip: Bool = false,
                driverOptions: [String: String] = [:]) {
        self.labelSize = labelSize
        self.orientation = orientation
        self.flip = flip
        self.driverOptions = driverOptions
    }

    public var portrait: Bool { orientation == "portrait" }
    public var size: LabelSize { LabelSizes.get(labelSize) }
    public var pixels: (width: Int, height: Int) { size.pixels(portrait: portrait) }

    enum CodingKeys: String, CodingKey {
        case labelSize = "label_size", orientation, flip, driverOptions = "driver_options"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        labelSize = (try? c.decodeIfPresent(String.self, forKey: .labelSize)) ?? LabelSizes.defaultKey
        let o = (try? c.decodeIfPresent(String.self, forKey: .orientation)) ?? "landscape"
        orientation = o == "portrait" ? "portrait" : "landscape"
        flip = (try? c.decodeIfPresent(Bool.self, forKey: .flip)) ?? false
        driverOptions = (try? c.decodeIfPresent([String: String].self, forKey: .driverOptions)) ?? [:]
    }
}

/// The app's settings (config.json in the files folder).
public struct AppConfig: Codable, Equatable {
    public var printerName = "Brother QL-810W"
    public var dryRun = false                 // "Don't print (save image only)"
    public var darkMode = false
    public var label = LabelConfig()
    public var printEverySale = false
    public var giveaways = GiveawayMode.always
    public var printers: [String: PrinterSettings] = [:]
    public var notifications = true           // Mac notifications for problems
    public var menuBar = true                 // menu bar icon; closing the window keeps it running

    public init() {}

    public func settings(for printer: String) -> PrinterSettings {
        printers[printer] ?? PrinterSettings()
    }

    enum CodingKeys: String, CodingKey {
        case printerName = "printer_name", dryRun = "dry_run", darkMode = "dark_mode", label,
             printEverySale = "print_every_sale", giveaways, printers, notifications,
             menuBar = "menu_bar"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        printerName = (try? c.decodeIfPresent(String.self, forKey: .printerName)) ?? "Brother QL-810W"
        dryRun = (try? c.decodeIfPresent(Bool.self, forKey: .dryRun)) ?? false
        darkMode = (try? c.decodeIfPresent(Bool.self, forKey: .darkMode)) ?? false
        label = (try? c.decodeIfPresent(LabelConfig.self, forKey: .label)) ?? LabelConfig()
        printEverySale = (try? c.decodeIfPresent(Bool.self, forKey: .printEverySale)) ?? false
        giveaways = (try? c.decodeIfPresent(GiveawayMode.self, forKey: .giveaways)) ?? .always
        printers = (try? c.decodeIfPresent([String: PrinterSettings].self, forKey: .printers)) ?? [:]
        notifications = (try? c.decodeIfPresent(Bool.self, forKey: .notifications)) ?? true
        menuBar = (try? c.decodeIfPresent(Bool.self, forKey: .menuBar)) ?? true
    }

    public func jsonData() -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return (try? enc.encode(self)) ?? Data("{}".utf8)
    }

    /// The saved settings. If the file can't be read (e.g. it was damaged), it's kept as
    /// config.damaged.json and the defaults are used, so the app still opens.
    public static func load(from url: URL = AppInfo.configURL) -> AppConfig {
        guard let data = try? Data(contentsOf: url) else { return AppConfig() }
        if let cfg = try? JSONDecoder().decode(AppConfig.self, from: data) { return cfg }
        let damaged = url.deletingLastPathComponent().appendingPathComponent("config.damaged.json")
        try? FileManager.default.removeItem(at: damaged)
        try? FileManager.default.moveItem(at: url, to: damaged)
        return AppConfig()
    }

    public func save(to url: URL = AppInfo.configURL) {
        try? jsonData().write(to: url, options: .atomic)
    }
}
