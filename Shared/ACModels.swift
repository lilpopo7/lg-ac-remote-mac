import Foundation

/// Operation mode, using the ThinQ v2 `airState.opMode` values.
enum ACMode: Int, Codable, CaseIterable, Identifiable, Sendable {
    case cool = 0, dry = 1, fan = 2, auto = 3

    var id: Int { rawValue }
    var title: String {
        switch self { case .cool: "Cool"; case .dry: "Dry"; case .fan: "Fan"; case .auto: "Auto" }
    }
    var symbol: String {
        switch self { case .cool: "snowflake"; case .dry: "drop"; case .fan: "fan"; case .auto: "a.circle" }
    }
    /// ThinQ Connect (official API) job mode name.
    var officialName: String {
        switch self { case .cool: "COOL"; case .dry: "AIR_DRY"; case .fan: "FAN"; case .auto: "AUTO" }
    }
    init?(officialName: String) {
        guard let m = ACMode.allCases.first(where: { $0.officialName == officialName }) else { return nil }
        self = m
    }
}

/// Fan speed, using ThinQ v2 `airState.windStrength` values (2…6 = the LG app's speeds 1…5, 8 = Auto/Nature).
enum FanSpeed: Int, Codable, CaseIterable, Identifiable, Sendable {
    case one = 2, two = 3, three = 4, four = 5, five = 6, auto = 8

    var id: Int { rawValue }
    var title: String {
        switch self {
        case .one: "1"; case .two: "2"; case .three: "3"; case .four: "4"; case .five: "5"; case .auto: "Auto"
        }
    }
    var longTitle: String { self == .auto ? "Auto" : "Speed \(title)" }
    /// The official API only has LOW/MID/HIGH/AUTO.
    var officialName: String {
        switch self { case .one, .two: "LOW"; case .three: "MID"; case .four, .five: "HIGH"; case .auto: "AUTO" }
    }
    init?(officialName: String) {
        switch officialName { case "LOW": self = .one; case "MID": self = .three; case "HIGH": self = .five; case "AUTO": self = .auto; default: return nil }
    }
}

/// A snapshot of the AC, merged from both APIs.
struct ACState: Codable, Equatable, Sendable {
    var alias: String = "AC"
    var online: Bool = true
    var isOn: Bool = false
    var modeRaw: Int = 0
    var targetTemp: Double = 24
    var roomTemp: Double?
    var fanRaw: Int = FanSpeed.five.rawValue
    var jet: Bool = false
    /// Air purification (LG "Air Clean"/ionizer), an add-on that runs alongside the mode. nil = not reported.
    var airClean: Bool?
    var powerWatts: Int?
    var swingUpDown: Bool?
    var swingLeftRight: Bool?
    var sleepTimerMinutes: Int?   // minutes left, nil = not set
    var offTimerMinutes: Int?
    var onTimerMinutes: Int?
    var filterUsedHours: Int?
    var updated: Date = .now
    var usedFallbackAPI: Bool = false

    var mode: ACMode? { ACMode(rawValue: modeRaw) }
    var fan: FanSpeed? { FanSpeed(rawValue: fanRaw) }

    var summary: String {
        guard online else { return "\(alias) is offline." }
        guard isOn else { return "\(alias) is off." + (roomTemp.map { " Room is \($0.tempString)." } ?? "") }
        var parts = ["\(alias) is on"]
        if jet { parts.append("in Jet mode") } else if let m = mode { parts.append("in \(m.title) mode") }
        if mode == .cool || mode == .auto || jet { parts.append("set to \(targetTemp.tempString)") }
        if let r = roomTemp { parts.append("room \(r.tempString)") }
        if !jet, let f = fan { parts.append("fan \(f.title.lowercased())") }
        return parts.joined(separator: ", ") + "."
    }

    static let placeholder = ACState(alias: "Living Room AC", online: true, isOn: true, modeRaw: 0, targetTemp: 24, roomTemp: 28.5,
                                     fanRaw: 6, jet: false, powerWatts: 1010)
}

/// A timed Jet run started by this app; when it ends the previous settings are put back.
struct JetSession: Codable, Equatable, Sendable {
    var startedAt: Date
    var endsAt: Date
    var previousModeRaw: Int
    var previousTarget: Double
    var previousFanRaw: Int
    /// When Jet was last switched on (by starting, or by re-arming after the AC's own ~30-minute limit).
    var armedAt: Date?

    var restoreDescription: String {
        let fan = FanSpeed(rawValue: previousFanRaw)?.longTitle.lowercased() ?? "previous fan"
        return "\(previousTarget.tempString), \(fan)"
    }
}

struct RecentTarget: Codable, Equatable, Sendable {
    var value: Double
    var at: Date

    /// How long a fresh pick overrides LG's readback.
    static let holdSeconds: TimeInterval = 10
    var isFresh: Bool { Date().timeIntervalSince(at) < Self.holdSeconds }
}

extension Double {
    /// "24" or "24.5"
    var tempNumber: String {
        let rounded = (self * 2).rounded() / 2
        return rounded == rounded.rounded() ? "\(Int(rounded))" : String(format: "%.1f", rounded)
    }

    /// "24°" or "24.5°"
    var tempString: String {
        let rounded = (self * 2).rounded() / 2
        return rounded == rounded.rounded() ? "\(Int(rounded))°" : String(format: "%.1f°", rounded)
    }
}
