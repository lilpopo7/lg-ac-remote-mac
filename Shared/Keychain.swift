import Foundation
import Security

enum KeychainError: LocalizedError {
    case notFound(String)
    case status(OSStatus, String)

    var errorDescription: String? {
        switch self {
        case .notFound(let what): return "\(what) isn't in the Keychain."
        case .status(let s, let what):
            let msg = SecCopyErrorMessageString(s, nil) as String? ?? "OSStatus \(s)"
            return "Keychain error reading \(what): \(msg)"
        }
    }
}

enum Keychain {
    /// Reads a generic password from the user's login (file-based) keychain.
    /// The first read by each app shows a macOS prompt; choose "Always Allow".
    static func readLogin(service: String, account: String) throws -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
            kSecUseDataProtectionKeychain as String: false,
        ]
        return try copyString(query, what: service)
    }

    /// Reads from the data-protection keychain, shared between the app and the widget.
    static func readShared(service: String, account: String, group: String) throws -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrAccessGroup as String: group,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
            kSecUseDataProtectionKeychain as String: true,
        ]
        return try copyString(query, what: service)
    }

    static func writeShared(_ value: String, service: String, account: String, group: String) throws {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrAccessGroup as String: group,
            kSecUseDataProtectionKeychain as String: true,
        ]
        let data = Data(value.utf8)
        let update: [String: Any] = [kSecValueData as String: data]
        var status = SecItemUpdate(base as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var add = base
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            add[kSecAttrLabel as String] = "AC Remote (\(service))"
            status = SecItemAdd(add as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw KeychainError.status(status, service) }
    }

    private static func copyString(_ query: [String: Any], what: String) throws -> String {
        var out: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &out)
        if status == errSecItemNotFound { throw KeychainError.notFound(what) }
        guard status == errSecSuccess, let data = out as? Data,
              let s = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !s.isEmpty else { throw KeychainError.status(status, what) }
        return s
    }
}

/// Where the app gets LG credentials. Values are never logged or written anywhere but the Keychain.
enum CredentialStore {
    enum Kind { case refreshToken, pat }

    /// Returns the credential, preferring the shared copy. The app (not the widget) refreshes
    /// the shared copy from the user's own login-keychain item so later edits there are picked up.
    static func read(_ kind: Kind) throws -> String {
        let (loginService, sharedService, label) = names(kind)
        let account = AppConfig.keychainAccount
        let group = AppConfig.keychainGroup

        if !AppConfig.isWidgetExtension {
            if let value = try? Keychain.readLogin(service: loginService, account: account) {
                if let group, (try? Keychain.readShared(service: sharedService, account: account, group: group)) != value {
                    try? Keychain.writeShared(value, service: sharedService, account: account, group: group)
                }
                return value
            }
        }
        if let group, let value = try? Keychain.readShared(service: sharedService, account: account, group: group) {
            return value
        }
        if AppConfig.isWidgetExtension, group == nil {
            // Unsigned build: no shared group, fall back to the login keychain (may prompt).
            return try Keychain.readLogin(service: loginService, account: account)
        }
        throw KeychainError.notFound(label)
    }

    /// Called by the app at launch so the widget has credentials even before the first command.
    static func syncSharedCopies() {
        _ = try? read(.refreshToken)
        _ = try? read(.pat)
    }

    private static func names(_ kind: Kind) -> (String, String, String) {
        switch kind {
        case .refreshToken: return (AppConfig.refreshTokenService, AppConfig.sharedRefreshService, "LG ThinQ refresh token (lg-thinq-refresh)")
        case .pat: return (AppConfig.patService, AppConfig.sharedPATService, "LG ThinQ Connect token (lg-thinq-pat)")
        }
    }
}
