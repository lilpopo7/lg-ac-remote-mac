import Foundation

/// Non-secret state shared by the app and the widget through the App Group.
/// Credentials never go here; they live only in the Keychain.
final class SharedStore: @unchecked Sendable {
    static let shared = SharedStore()

    let defaults: UserDefaults

    private init() {
        defaults = AppConfig.appGroup.flatMap { UserDefaults(suiteName: $0) } ?? .standard
    }

    var lastState: ACState? {
        get { decode(ACState.self, "lastState") }
        set { encode(newValue, "lastState") }
    }

    var jetSession: JetSession? {
        get { decode(JetSession.self, "jetSession") }
        set { encode(newValue, "jetSession") }
    }

    /// The last temperature someone picked (app, widget or Shortcuts). For a few seconds it wins over LG's
    /// readback, which can still show the old value while the AC catches up.
    var recentTarget: RecentTarget? {
        get { decode(RecentTarget.self, "recentTarget") }
        set { encode(newValue, "recentTarget") }
    }

    // Cached ThinQ identifiers (not secrets).
    var v2BaseURL: String? {
        get { defaults.string(forKey: "v2BaseURL") }
        set { defaults.set(newValue, forKey: "v2BaseURL") }
    }
    var v2UserNumber: String? {
        get { defaults.string(forKey: "v2UserNumber") }
        set { defaults.set(newValue, forKey: "v2UserNumber") }
    }
    var v2DeviceID: String? {
        get { defaults.string(forKey: "v2DeviceID") }
        set { defaults.set(newValue, forKey: "v2DeviceID") }
    }
    var officialDeviceID: String? {
        get { defaults.string(forKey: "officialDeviceID") }
        set { defaults.set(newValue, forKey: "officialDeviceID") }
    }

    private func decode<T: Decodable>(_ type: T.Type, _ key: String) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private func encode<T: Encodable>(_ value: T?, _ key: String) {
        if let value, let data = try? JSONEncoder().encode(value) {
            defaults.set(data, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }
}
