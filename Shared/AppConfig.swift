import Foundation

/// Static configuration shared by the app and the widget extension.
/// Per-person values (team, bundle IDs, country) come from Base.xcconfig / Local.xcconfig via Info.plist.
enum AppConfig {
    /// Your LG ThinQ account's country and language, e.g. "NG" / "en-NG" or "US" / "en-US".
    static let country = (info("ACCountry") ?? Locale.current.region?.identifier ?? "US").uppercased()
    static let language = info("ACLanguage") ?? "en-\(country)"

    /// The user's own Keychain items (created with `security add-generic-password`, see docs/SETUP.md).
    static let keychainAccount = "ac-widget"
    static let refreshTokenService = "lg-thinq-refresh"   // ThinQ v2 (app API) refresh token
    static let patService = "lg-thinq-pat"                // ThinQ Connect (official API) personal access token

    /// Copies of the above in the data-protection Keychain, shared with the widget via an access group.
    static let sharedRefreshService = "ac-remote.shared.lg-thinq-refresh"
    static let sharedPATService = "ac-remote.shared.lg-thinq-pat"

    /// Jet holds this target temperature (fixed by the AC firmware on the model this was built with).
    static let jetTemperature = 18.0
    static let defaultJetMinutes = 30
    static let minTemp = 16.0
    static let maxTemp = 30.0

    static var appGroup: String? { teamScoped("ACAppGroup") }
    static var keychainGroup: String? { teamScoped("ACKeychainGroup") }

    static var isWidgetExtension: Bool { Bundle.main.bundleURL.pathExtension == "appex" }

    /// ThinQ Connect (official API) server for your region: aic = Americas, eic = Europe/Middle East/Africa,
    /// kic = Asia/Pacific. Override with AC_THINQ_REGION in Local.xcconfig if yours is different.
    static var thinqConnectRegion: String {
        if let r = info("ACThinQRegion")?.lowercased(), ["aic", "eic", "kic"].contains(r) { return r }
        let americas: Set = ["US", "CA", "MX", "BR", "AR", "CL", "CO", "PE", "EC", "VE", "UY", "PY", "BO", "CR", "PA",
                             "GT", "HN", "SV", "NI", "DO", "PR", "JM", "TT", "BS", "BB"]
        let asiaPacific: Set = ["KR", "JP", "CN", "TW", "HK", "MO", "SG", "MY", "TH", "VN", "PH", "ID", "IN", "AU", "NZ",
                                "BD", "LK", "NP", "PK", "MM", "KH", "LA", "MN"]
        if americas.contains(country) { return "aic" }
        if asiaPacific.contains(country) { return "kic" }
        return "eic"
    }

    private static func info(_ key: String) -> String? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: key) as? String,
              !value.isEmpty, !value.contains("$(") else { return nil }
        return value
    }

    /// Info.plist values look like "TEAMID.com.yourname…"; an unsigned build leaves them as ".com.yourname…".
    private static func teamScoped(_ key: String) -> String? {
        guard let value = info(key), !value.hasPrefix(".") else { return nil }
        return value
    }
}
