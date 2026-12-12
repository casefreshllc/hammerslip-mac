import Foundation
import Security

/// Keeps the Whatnot token in the Mac's Keychain (encrypted), not in a file.
///
/// The app is signed without an Apple developer certificate, so every new version looks like a
/// different app to the Keychain. To avoid a password prompt after each update, the token's
/// entry lets HammerSlip read it without asking (it never asks; if the Keychain wants to, the
/// read just fails and the app asks for the token again).
public enum Keychain {
    public static var service = AppInfo.env("HAMMERSLIP_KEYCHAIN_SERVICE") ?? "com.casefresh.hammerslip.swift"
    static let account = "whatnot-token"

    static func base() -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    public static func read() -> String? {
        var q = base()
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        q[kSecUseAuthenticationUI as String] = kSecUseAuthenticationUIFail
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    @discardableResult
    public static func save(_ token: String) -> Bool {
        delete()
        if token.isEmpty { return true }
        var q = base()
        q[kSecValueData as String] = Data(token.utf8)
        q[kSecAttrLabel as String] = "HammerSlip Whatnot token"
        if let access = openAccess() { q[kSecAttrAccess as String] = access }
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }

    public static func delete() {
        var q = base()
        q[kSecUseAuthenticationUI as String] = kSecUseAuthenticationUIFail
        SecItemDelete(q as CFDictionary)
    }

    /// An access rule that doesn't tie the entry to this exact build of the app.
    static func openAccess() -> SecAccess? {
        var access: SecAccess?
        guard SecAccessCreate("HammerSlip" as CFString, nil, &access) == errSecSuccess, let a = access else { return nil }
        var list: CFArray?
        guard SecAccessCopyACLList(a, &list) == errSecSuccess, let acls = list as [AnyObject]? else { return a }
        for obj in acls {
            let acl = obj as! SecACL
            var apps: CFArray?
            var desc: CFString?
            var prompt = SecKeychainPromptSelector()
            SecACLCopyContents(acl, &apps, &desc, &prompt)
            SecACLSetContents(acl, nil, desc ?? ("HammerSlip" as CFString), prompt)
        }
        return a
    }
}
