import AppIntents

// These intents are compiled into both the app (Shortcuts/Siri) and the widget (buttons).
// The widget copies are hidden from Shortcuts so actions aren't listed twice.

enum ACModeOption: String, AppEnum {
    case cool, dry, fan, auto

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "AC Mode"
    static let caseDisplayRepresentations: [ACModeOption: DisplayRepresentation] = [
        .cool: "Cool", .dry: "Dry", .fan: "Fan", .auto: "Auto",
    ]
    var mode: ACMode {
        switch self { case .cool: .cool; case .dry: .dry; case .fan: .fan; case .auto: .auto }
    }
}

enum FanSpeedOption: String, AppEnum {
    case one, two, three, four, five, auto

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Fan Speed"
    static let caseDisplayRepresentations: [FanSpeedOption: DisplayRepresentation] = [
        .one: "1 (lowest)", .two: "2", .three: "3", .four: "4", .five: "5 (highest)", .auto: "Auto",
    ]
    var speed: FanSpeed {
        switch self { case .one: .one; case .two: .two; case .three: .three; case .four: .four; case .five: .five; case .auto: .auto }
    }
}

struct TurnOnACIntent: AppIntent {
    static let title: LocalizedStringResource = "Turn On AC"
    static let description = IntentDescription("Turns the air conditioner on.")
    #if WIDGET_EXTENSION
    static let isDiscoverable = false
    #endif

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let s = try await ACService.shared.setPower(true)
        return .result(dialog: "\(s.alias) is on.")
    }
}

struct TurnOffACIntent: AppIntent {
    static let title: LocalizedStringResource = "Turn Off AC"
    static let description = IntentDescription("Turns the air conditioner off.")
    #if WIDGET_EXTENSION
    static let isDiscoverable = false
    #endif

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let s = try await ACService.shared.setPower(false)
        return .result(dialog: "\(s.alias) is off.")
    }
}

struct TogglePowerIntent: AppIntent {
    static let title: LocalizedStringResource = "Toggle AC Power"
    static let description = IntentDescription("Turns the air conditioner on if it's off, or off if it's on.")
    #if WIDGET_EXTENSION
    static let isDiscoverable = false
    #endif

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let s = try await ACService.shared.togglePower()
        return .result(dialog: "\(s.alias) is \(s.isOn ? "on" : "off").")
    }
}

struct SetTemperatureIntent: AppIntent {
    static let title: LocalizedStringResource = "Set AC Temperature"
    static let description = IntentDescription("Sets the target temperature (16–30 °C, half degrees allowed). Ends Jet if it's running.")
    #if WIDGET_EXTENSION
    static let isDiscoverable = false
    #endif

    @Parameter(title: "Temperature (°C)", default: 24)
    var temperature: Double

    static var parameterSummary: some ParameterSummary { Summary("Set AC to \(\.$temperature) °C") }

    init() {}
    init(temperature: Double) { self.temperature = temperature }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let s = try await ACService.shared.setTarget(temperature)
        return .result(dialog: "Set to \(s.targetTemp.tempString)")
    }
}

struct TemperatureUpIntent: AppIntent {
    static let title: LocalizedStringResource = "Make AC Warmer"
    static let description = IntentDescription("Raises the target temperature to the next whole degree. Quick repeated taps add up.")
    #if WIDGET_EXTENSION
    static let isDiscoverable = false
    #endif

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let s = try await ACService.shared.adjustTarget(by: 1)
        return .result(dialog: "Set to \(s.targetTemp.tempString)")
    }
}

struct TemperatureDownIntent: AppIntent {
    static let title: LocalizedStringResource = "Make AC Cooler"
    static let description = IntentDescription("Lowers the target temperature to the next whole degree. Quick repeated taps add up.")
    #if WIDGET_EXTENSION
    static let isDiscoverable = false
    #endif

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let s = try await ACService.shared.adjustTarget(by: -1)
        return .result(dialog: "Set to \(s.targetTemp.tempString)")
    }
}

struct SetFanSpeedIntent: AppIntent {
    static let title: LocalizedStringResource = "Set AC Fan Speed"
    static let description = IntentDescription("Sets the fan to speed 1–5 or Auto. For a stronger fan than 5, use Start Jet.")
    #if WIDGET_EXTENSION
    static let isDiscoverable = false
    #endif

    @Parameter(title: "Speed", default: .five)
    var speed: FanSpeedOption

    static var parameterSummary: some ParameterSummary { Summary("Set AC fan to \(\.$speed)") }

    init() {}
    init(speed: FanSpeedOption) { self.speed = speed }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let s = try await ACService.shared.setFan(speed.speed)
        return .result(dialog: "Fan set to \(s.fan?.longTitle.lowercased() ?? speed.rawValue).")
    }
}

struct CycleFanSpeedIntent: AppIntent {
    static let title: LocalizedStringResource = "Next AC Fan Speed"
    static let description = IntentDescription("Steps the fan through 1, 2, 3, 4, 5, Auto.")
    #if WIDGET_EXTENSION
    static let isDiscoverable = false
    #endif

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let current = try await ACService.shared.currentState(maxAge: 30)
        let all = FanSpeed.allCases
        let next: FanSpeed = current.fan.flatMap { f in all.firstIndex(of: f).map { all[($0 + 1) % all.count] } } ?? .one
        let s = try await ACService.shared.setFan(next)
        return .result(dialog: "Fan set to \(s.fan?.longTitle.lowercased() ?? next.title).")
    }
}

struct SetACModeIntent: AppIntent {
    static let title: LocalizedStringResource = "Set AC Mode"
    static let description = IntentDescription("Switches between Cool, Dry, Fan and Auto.")
    #if WIDGET_EXTENSION
    static let isDiscoverable = false
    #endif

    @Parameter(title: "Mode", default: .cool)
    var mode: ACModeOption

    static var parameterSummary: some ParameterSummary { Summary("Set AC to \(\.$mode) mode") }

    init() {}
    init(mode: ACModeOption) { self.mode = mode }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let s = try await ACService.shared.setMode(mode.mode)
        return .result(dialog: "\(s.alias) is in \(mode.mode.title) mode.")
    }
}

struct StartJetIntent: AppIntent {
    static let title: LocalizedStringResource = "Start Jet"
    static let description = IntentDescription("The strongest fan. Runs Jet (the AC holds 18 °C) for the chosen time, then puts your previous mode, temperature and fan speed back.")
    #if WIDGET_EXTENSION
    static let isDiscoverable = false
    #endif

    @Parameter(title: "Minutes", default: 30, inclusiveRange: (5, 180))
    var minutes: Int

    static var parameterSummary: some ParameterSummary { Summary("Start Jet for \(\.$minutes) minutes") }

    init() {}
    init(minutes: Int) { self.minutes = minutes }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        _ = try await ACService.shared.startJet(minutes: minutes)
        let back = SharedStore.shared.jetSession?.restoreDescription ?? "your previous settings"
        return .result(dialog: "Jet is on for \(minutes) minutes, then back to \(back).")
    }
}

struct StopJetIntent: AppIntent {
    static let title: LocalizedStringResource = "Stop Jet"
    static let description = IntentDescription("Ends Jet now and puts your previous settings back.")
    #if WIDGET_EXTENSION
    static let isDiscoverable = false
    #endif

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let s = try await ACService.shared.stopJet()
        return .result(dialog: "Jet stopped. Back to \(s.targetTemp.tempString).")
    }
}

struct MaxCoolIntent: AppIntent {
    static let title: LocalizedStringResource = "Max Cool"
    static let description = IntentDescription("Cool mode at 16 °C with fan speed 5 (no time limit).")
    #if WIDGET_EXTENSION
    static let isDiscoverable = false
    #endif

    func perform() async throws -> some IntentResult & ProvidesDialog {
        _ = try await ACService.shared.maxCool()
        return .result(dialog: "Max cool: 16 °C, fan 5.")
    }
}

struct SetSleepTimerIntent: AppIntent {
    static let title: LocalizedStringResource = "Set AC Sleep Timer"
    static let description = IntentDescription("Turns the AC off after the given minutes. 0 cancels the timer.")
    #if WIDGET_EXTENSION
    static let isDiscoverable = false
    #endif

    @Parameter(title: "Minutes", default: 120, inclusiveRange: (0, 720))
    var minutes: Int

    static var parameterSummary: some ParameterSummary { Summary("Sleep timer: \(\.$minutes) minutes") }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        _ = try await ACService.shared.setSleepTimer(minutes: minutes > 0 ? minutes : nil)
        return .result(dialog: minutes > 0 ? "Sleep timer set for \(minutes) minutes." : "Sleep timer cancelled.")
    }
}

struct GetACStatusIntent: AppIntent {
    static let title: LocalizedStringResource = "Get AC Status"
    static let description = IntentDescription("Reads the AC's power, mode, temperatures and fan speed.")
    #if WIDGET_EXTENSION
    static let isDiscoverable = false
    #endif

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let s = try await ACService.shared.refresh()
        return .result(value: s.summary, dialog: "\(s.summary)")
    }
}

struct SetAirPurificationIntent: AppIntent {
    static let title: LocalizedStringResource = "Set AC Air Purification"
    static let description = IntentDescription("Turns the AC's air purification (ionizer) on or off. It runs alongside the current mode.")
    #if WIDGET_EXTENSION
    static let isDiscoverable = false
    #endif

    @Parameter(title: "On", default: true)
    var on: Bool

    static var parameterSummary: some ParameterSummary { Summary("Turn AC air purification \(\.$on)") }

    init() {}
    init(on: Bool) { self.on = on }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        _ = try await ACService.shared.setAirClean(on)
        return .result(dialog: on ? "Air purification is on." : "Air purification is off.")
    }
}
