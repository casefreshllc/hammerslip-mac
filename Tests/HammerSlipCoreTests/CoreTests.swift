import CoreGraphics
import XCTest
@testable import HammerSlipCore

final class LabelSizesTests: XCTestCase {
    func testOrderNamesAndPixelsMatchThePythonVersion() {
        XCTAssertEqual(LabelSizes.all.map(\.key),
                       ["12x12mm", "23x23mm", "29x90mm", "29x52mm", "39x48mm", "58x58mm", "29x62mm",
                        "62x100mm", "60x86mm", "38x90mm", "4x6in"])
        XCTAssertEqual(LabelSizes.all.map(\.name),
                       ["0.5\" × 0.5\"", "1\" × 1\"", "1.1\" × 3.5\"", "2\" × 1\"", "2\" × 1.5\"",
                        "2.25\" × 2\"", "2.4\" × 1.1\"", "2.4\" × 3.9\"", "3\" × 2\"", "3.5\" × 1.5\"",
                        "6\" × 4\""])
        let px = LabelSizes.all.map { s -> [Int] in let p = s.pixels(); return [p.width, p.height] }
        XCTAssertEqual(px, [[70, 70], [200, 200], [991, 306], [542, 271], [495, 389], [613, 613],
                            [696, 271], [1109, 696], [944, 637], [991, 413], [1800, 1200]])
        let portrait = LabelSizes.get("29x62mm").pixels(portrait: true)
        XCTAssertEqual([portrait.width, portrait.height], [271, 696])
    }

    func testGetFallsBackAndReplaces() {
        XCTAssertEqual(LabelSizes.get("24x24mm").key, "23x23mm")
        XCTAssertEqual(LabelSizes.get("nonsense").key, "29x62mm")
    }

    func testFmtRoundsHalfUp() {
        XCTAssertEqual(LabelSizes.fmt(2.44), "2.4")
        XCTAssertEqual(LabelSizes.fmt(1.46), "1.5")
        XCTAssertEqual(LabelSizes.fmt(1.45), "1.5")
        XCTAssertEqual(LabelSizes.fmt(6), "6")
        XCTAssertEqual(LabelSizes.fmt(10), "10")
    }

    func testDriverNames() {
        let s = LabelSizes.get("29x62mm")
        XCTAssertEqual(LabelSizes.driverName(for: s, in: ["29x90mm", "62x29mm_Custom", "29x62mm", "Custom.WIDTHxHEIGHT"]), "29x62mm")
        XCTAssertEqual(LabelSizes.driverName(for: s, in: ["62x29"]), "62x29")
        XCTAssertNil(LabelSizes.driverName(for: s, in: ["29x90mm", "Letter"]))
        let big = LabelSizes.get("4x6in")
        XCTAssertEqual(LabelSizes.driverName(for: big, in: ["Letter", "w288h432"]), "w288h432")
        XCTAssertEqual(LabelSizes.driverName(for: big, in: ["4.00x6.00in"]), "4.00x6.00in")
        XCTAssertEqual(LabelSizes.driverName(for: big, in: ["4x6"]), "4x6")
        XCTAssertEqual(LabelSizes.customMedia(big), "Custom.4x6in")
        XCTAssertEqual(LabelSizes.customMedia(s), "Custom.1.1x2.4in")
    }
}

final class RulesTests: XCTestCase {
    func testEveryCombination() {
        for g in [true, false] {
            for already in [true, false] {
                for every in [true, false] {
                    for mode in GiveawayMode.allCases {
                        let expected: Bool
                        if g {
                            expected = mode == .always ? true : mode == .never ? false : !already
                        } else {
                            expected = every ? true : !already
                        }
                        XCTAssertEqual(shouldPrint(isGiveaway: g, alreadyLabeled: already, printEverySale: every,
                                                   giveawayMode: mode), expected, "\(g) \(already) \(every) \(mode)")
                    }
                }
            }
        }
        XCTAssertEqual(GiveawayMode.allCases.map(\.title), ["Always Print", "Never Print", "Only if first label"])
    }
}

final class ConfigTests: XCTestCase {
    func testRoundTripAndDefaults() throws {
        var c = AppConfig()
        c.label.footerText = "HoneyDab3D"
        c.giveaways = .first
        c.printers["QL"] = PrinterSettings(labelSize: "62x100mm", orientation: "portrait", flip: true,
                                           driverOptions: ["CutMedia": "EndOfJob"])
        let back = try JSONDecoder().decode(AppConfig.self, from: c.jsonData())
        XCTAssertEqual(back, c)
        let partial = try JSONDecoder().decode(AppConfig.self, from: Data(#"{"dry_run": true, "label": {}}"#.utf8))
        XCTAssertTrue(partial.dryRun)
        XCTAssertTrue(partial.label.showAtSign)
        XCTAssertEqual(partial.giveaways, .always)
    }

    func testDamagedSettingsAreKeptAside() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("config.json")
        try Data("{not json".utf8).write(to: url)
        XCTAssertEqual(AppConfig.load(from: url), AppConfig())
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("config.damaged.json").path))
    }
}

final class CUPSTests: XCTestCase {
    func testParseDriverOptions() {
        let text = """
        PageSize/Media Size: 29x62mm *29x90mm 62x100mm Custom.WIDTHxHEIGHT
        CutMedia/Cut Media: None *EndOfPage EndOfJob
        cupsPrintQuality: Normal *High
        junk line
        """
        let o = CUPS.parseDriverOptions(text)
        XCTAssertEqual(o.map(\.key), ["PageSize", "CutMedia", "cupsPrintQuality"])
        XCTAssertEqual(o[0].label, "Media Size")
        XCTAssertEqual(o[0].defaultChoice, "29x90mm")
        XCTAssertEqual(o[1].choices, ["None", "EndOfPage", "EndOfJob"])
        XCTAssertEqual(o[2].label, "cupsPrintQuality")
        XCTAssertEqual(CUPS.paperSizes(o)?.first, "29x62mm")
    }

    func testMediaPageMM() {
        func check(_ name: String, _ w: Double, _ h: Double) {
            guard let p = CUPS.mediaPageMM(name) else { return XCTFail("no size for \(name)") }
            XCTAssertEqual(p.0, w, accuracy: 0.01, name)
            XCTAssertEqual(p.1, h, accuracy: 0.01, name)
        }
        check("29x62mm", 29, 62)
        check("Custom.4x6in", 101.6, 152.4)
        check("w288h432", 101.6, 152.4)
        check("4x6", 101.6, 152.4)
        check("62x100", 62, 100)
        check("62x29mm_Custom", 62, 29)
        XCTAssertNil(CUPS.mediaPageMM("Letter"))
        XCTAssertNil(CUPS.mediaPageMM(""))
    }

    func testFindPrinter() {
        XCTAssertEqual(CUPS.findPrinter(preferred: "B", among: ["A", "B"]), "B")
        XCTAssertEqual(CUPS.findPrinter(preferred: "Brother QL-810W", among: ["HP", "Brother_QL_810W"]), "Brother_QL_810W")
        XCTAssertNil(CUPS.findPrinter(preferred: "X", among: ["HP"]))
    }
}

final class SupportTests: XCTestCase {
    func testHideBuyers() {
        let t = "[sales list] bob | printed\n[sales list] bob_smith | printed\nHammerSlip - Bob.x\nbobcat"
        let out = Diagnostics.hideBuyers(t, ["bob", "bob_smith", "?"])
        XCTAssertEqual(out, "[sales list] [buyer] | printed\n[sales list] [buyer] | printed\nHammerSlip - [buyer].x\nbobcat")
    }

    func testVersions() {
        XCTAssertTrue(Updater.isNewer("2.0.1", than: "2.0.0"))
        XCTAssertTrue(Updater.isNewer("v2.1", than: "2.0.9"))
        XCTAssertFalse(Updater.isNewer("2.0.0", than: "2.0.0"))
        XCTAssertFalse(Updater.isNewer("1.9.0", than: "2.0.0"))
    }

    func testSalesLogCSVAndRetire() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let log = dir.appendingPathComponent("sales_log.csv"), old = dir.appendingPathComponent("Sales Logs")
        let when = DateComponents(calendar: Calendar.current, year: 2026, month: 10, day: 1, hour: 23, minute: 30).date!
        SalesLog.append(user: "amy", status: "printed", item: "Cards, \"rare\"", price: "$5", source: "order", at: when, url: log)
        let text = try String(contentsOf: log, encoding: .utf8)
        XCTAssertEqual(text, "timestamp,username,status,item,price,order\r\n2026-10-01T23:30:00,amy,printed,\"Cards, \"\"rare\"\"\",$5,order\r\n")
        SalesLog.retireOld(url: log, oldLogs: old)
        XCTAssertFalse(FileManager.default.fileExists(atPath: log.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: old.appendingPathComponent("sales_log_2026-10-01_2330.csv").path))
    }
}

final class KeychainTests: XCTestCase {
    func testTokenGoesInTheKeychainNotTheFile() throws {
        Keychain.service = "com.casefresh.hammerslip.swift.unittest"
        defer { Keychain.delete() }
        XCTAssertTrue(Keychain.save("abc123"))
        XCTAssertEqual(Keychain.read(), "abc123")
        XCTAssertTrue(Keychain.save("def456"))
        XCTAssertEqual(Keychain.read(), "def456")
        Keychain.delete()
        XCTAssertNil(Keychain.read())

        // A token left in whatnot.json (as 2.0.0 kept it) moves to the Keychain.
        let file = AppInfo.settingsDir.appendingPathComponent("whatnot.json")
        try FileManager.default.createDirectory(at: AppInfo.settingsDir, withIntermediateDirectories: true)
        try Data(#"{"token": "old-file-token", "live_only": false}"#.utf8).write(to: file)
        let s = WhatnotSettings.load()
        XCTAssertEqual(s, WhatnotSettings(token: "old-file-token", liveOnly: false))
        XCTAssertEqual(Keychain.read(), "old-file-token")
        let saved = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any]
        XCTAssertNil(saved["token"], "token should no longer be in the file")
        XCTAssertEqual(saved["live_only"] as? Bool, false)
        XCTAssertEqual(WhatnotSettings.load(), s)
    }
}
