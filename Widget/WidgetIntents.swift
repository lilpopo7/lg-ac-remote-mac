import AppIntents

// The widget's buttons. Interactive widgets run their buttons as App Intents inside the widget extension.
// They're hidden from Siri and the Shortcuts app (`isDiscoverable = false`); this project has no Siri support.

struct TogglePowerIntent: AppIntent {
    static let title: LocalizedStringResource = "Toggle AC Power"
    static let isDiscoverable = false
    func perform() async throws -> some IntentResult { _ = try await ACService.shared.togglePower(); return .result() }
}

struct TemperatureUpIntent: AppIntent {
    static let title: LocalizedStringResource = "Warmer"
    static let isDiscoverable = false
    func perform() async throws -> some IntentResult { _ = try await ACService.shared.adjustTarget(by: 1); return .result() }
}

struct TemperatureDownIntent: AppIntent {
    static let title: LocalizedStringResource = "Cooler"
    static let isDiscoverable = false
    func perform() async throws -> some IntentResult { _ = try await ACService.shared.adjustTarget(by: -1); return .result() }
}

struct SetTemperatureIntent: AppIntent {
    static let title: LocalizedStringResource = "Set Temperature"
    static let isDiscoverable = false

    @Parameter(title: "Temperature (°C)", default: 24)
    var temperature: Double

    init() {}
    init(temperature: Double) { self.temperature = temperature }

    func perform() async throws -> some IntentResult { _ = try await ACService.shared.setTarget(temperature); return .result() }
}

struct StartJetIntent: AppIntent {
    static let title: LocalizedStringResource = "Start Jet"
    static let isDiscoverable = false
    func perform() async throws -> some IntentResult {
        _ = try await ACService.shared.startJet(minutes: AppConfig.defaultJetMinutes)
        return .result()
    }
}

struct StopJetIntent: AppIntent {
    static let title: LocalizedStringResource = "Stop Jet"
    static let isDiscoverable = false
    func perform() async throws -> some IntentResult { _ = try await ACService.shared.stopJet(); return .result() }
}

struct MaxCoolIntent: AppIntent {
    static let title: LocalizedStringResource = "Max Cool"
    static let isDiscoverable = false
    func perform() async throws -> some IntentResult { _ = try await ACService.shared.maxCool(); return .result() }
}
