import CryptoKit
import Foundation

/// Checks for a newer version and installs it.
///
/// Every release on this repository has a small latest.json next to the .dmg:
///     {"version": "2.0.1", "notes_url": "...", "mac": {"url": ".../HammerSlip-2.0.1-mac.dmg", "sha256": "…"}}
/// The app reads it, and if the version is newer, downloads the .dmg, checks its SHA-256
/// fingerprint (so a damaged or tampered download is never installed), and a small helper
/// waits for the app to quit, copies the new app over this one and opens it.
public enum Updater {
    public struct Info {
        public let version: String
        public let url: String?
        public let sha256: String?
        public let notesURL: String?
    }

    public static var latestURL: URL {
        URL(string: AppInfo.env("HAMMERSLIP_UPDATE_URL")
            ?? "https://github.com/\(AppInfo.updatesRepo)/releases/latest/download/latest.json")!
    }

    public static func versionTuple(_ v: String) -> [Int] {
        var out = v.trimmed.drop(while: { $0 == "v" }).split(separator: ".", omittingEmptySubsequences: false)
            .map { Int(String($0.filter(\.isNumber))) ?? 0 }
        while out.count < 3 { out.append(0) }
        return out
    }

    public static func isNewer(_ latest: String, than current: String = AppInfo.version) -> Bool {
        versionTuple(current).lexicographicallyPrecedes(versionTuple(latest))
    }

    static func request(_ url: URL, timeout: TimeInterval) -> URLRequest {
        var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        r.setValue("HammerSlip/\(AppInfo.version) (Mac)", forHTTPHeaderField: "User-Agent")
        return r
    }

    /// The latest release's details. Throws AppError if they can't be read.
    public static func check() async throws -> Info {
        let data: Data
        do {
            let (d, r) = try await URLSession.shared.data(for: request(latestURL, timeout: 10))
            if let h = r as? HTTPURLResponse, h.statusCode != 200 { throw AppError("HTTP \(h.statusCode)") }
            data = d
        } catch {
            throw AppError("Couldn't reach the update server (\(error.localizedDescription)).")
        }
        guard let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let v = j["version"] else { throw AppError("The update information was unreadable.") }
        let mac = j["mac"] as? [String: Any]
        return Info(version: str(v), url: mac?["url"] as? String, sha256: mac?["sha256"] as? String,
                    notesURL: j["notes_url"] as? String)
    }

    public static func sha256(of url: URL) throws -> String {
        let d = try Data(contentsOf: url, options: .mappedIfSafe)
        return SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined()
    }

    /// Download the .dmg, check its fingerprint, and return where it is.
    public static func download(_ info: Info) async throws -> URL {
        guard let s = info.url, let url = URL(string: s), let want = info.sha256?.lowercased(), want.count == 64 else {
            throw AppError("The update is missing its download details.")
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("hs_update_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let dest = folder.appendingPathComponent(url.lastPathComponent.isEmpty ? "update.dmg" : url.lastPathComponent)
        do {
            let (tmp, r) = try await URLSession.shared.download(for: request(url, timeout: 60))
            if let h = r as? HTTPURLResponse, h.statusCode != 200 { throw AppError("HTTP \(h.statusCode)") }
            try FileManager.default.moveItem(at: tmp, to: dest)
        } catch {
            throw AppError("The download failed (\(error.localizedDescription)).")
        }
        if try sha256(of: dest) != want {
            try? FileManager.default.removeItem(at: dest)
            throw AppError("The download didn't match its fingerprint, so it wasn't installed. Please try again.")
        }
        return dest
    }

    /// Replaces the app with the new version once it has quit, then opens it.
    public static let macScript = #"""
    #!/bin/bash
    # Replaces the app with the new version once it has quit, then opens it.
    PID="$1"; APP="$2"; DMG="$3"
    for i in $(seq 1 60); do kill -0 "$PID" 2>/dev/null || break; sleep 0.5; done
    # Still open after 30 seconds: close it, so the new version doesn't open next to the old one.
    if kill -0 "$PID" 2>/dev/null; then
      kill "$PID" 2>/dev/null
      for i in $(seq 1 20); do kill -0 "$PID" 2>/dev/null || break; sleep 0.5; done
      kill -9 "$PID" 2>/dev/null
      sleep 1
    fi
    MNT="$(mktemp -d /tmp/hs_mnt.XXXXXX)"
    if ! hdiutil attach -nobrowse -readonly -mountpoint "$MNT" "$DMG" >/dev/null; then
      open "$DMG"; exit 1
    fi
    NEW="$(ls -d "$MNT"/*.app 2>/dev/null | head -1)"
    if [ -z "$NEW" ]; then hdiutil detach "$MNT" -quiet; open "$DMG"; exit 1; fi
    # The new version is installed under its own name, next to where the old one was.
    DEST="$(dirname "$APP")/$(basename "$NEW")"
    rm -rf "$APP.updating-old"
    if mv "$APP" "$APP.updating-old" && rm -rf "$DEST" && ditto "$NEW" "$DEST"; then
      rm -rf "$APP.updating-old"
    else
      rm -rf "$DEST"; mv "$APP.updating-old" "$APP" 2>/dev/null
      hdiutil detach "$MNT" -quiet; open "$DMG"; exit 1
    fi
    hdiutil detach "$MNT" -quiet
    rm -f "$DMG"
    open "$DEST"
    """#

    /// Start installing the downloaded .dmg. The app must quit right after this returns
    /// (the helper waits for it).
    public static func install(dmg: URL) throws {
        let app = Bundle.main.bundleURL
        let parent = app.deletingLastPathComponent()
        if app.pathExtension != "app" || !FileManager.default.isWritableFile(atPath: parent.path) {
            // Can't replace it ourselves (e.g. running from the .dmg): open the new .dmg so
            // it can be dragged into Applications by hand.
            _ = CUPS.run("/usr/bin/open", [dmg.path], timeout: 10)
            return
        }
        let script = dmg.deletingLastPathComponent().appendingPathComponent("install_update.sh")
        try Data(macScript.utf8).write(to: script)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = ["-c", "nohup /bin/bash \"$0\" \"$1\" \"$2\" \"$3\" >/dev/null 2>&1 &",
                       script.path, "\(ProcessInfo.processInfo.processIdentifier)", app.path, dmg.path]
        try p.run()
        p.waitUntilExit()
    }
}
