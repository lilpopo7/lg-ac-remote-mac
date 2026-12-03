import AppIntents

/// Siri / Spotlight / Shortcuts phrases. Every phrase must contain the app name ("AC Remote").
struct ACShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartJetIntent(),
                    phrases: ["Start Jet on \(.applicationName)", "Max fan on \(.applicationName)", "\(.applicationName) Jet"],
                    shortTitle: "Jet 30 min", systemImageName: "wind")
        AppShortcut(intent: StopJetIntent(),
                    phrases: ["Stop Jet on \(.applicationName)"],
                    shortTitle: "Stop Jet", systemImageName: "wind.circle")
        AppShortcut(intent: TurnOnACIntent(),
                    phrases: ["Turn on \(.applicationName)", "Switch on \(.applicationName)"],
                    shortTitle: "Turn On", systemImageName: "power")
        AppShortcut(intent: TurnOffACIntent(),
                    phrases: ["Turn off \(.applicationName)", "Switch off \(.applicationName)"],
                    shortTitle: "Turn Off", systemImageName: "power.circle")
        AppShortcut(intent: TemperatureDownIntent(),
                    phrases: ["Make \(.applicationName) cooler", "\(.applicationName) colder"],
                    shortTitle: "Cooler", systemImageName: "minus.circle")
        AppShortcut(intent: TemperatureUpIntent(),
                    phrases: ["Make \(.applicationName) warmer"],
                    shortTitle: "Warmer", systemImageName: "plus.circle")
        AppShortcut(intent: SetFanSpeedIntent(),
                    phrases: ["Set \(.applicationName) fan to \(\.$speed)", "\(.applicationName) fan \(\.$speed)"],
                    shortTitle: "Fan Speed", systemImageName: "fan")
        AppShortcut(intent: SetACModeIntent(),
                    phrases: ["Set \(.applicationName) to \(\.$mode) mode", "\(.applicationName) \(\.$mode) mode"],
                    shortTitle: "Mode", systemImageName: "snowflake")
        AppShortcut(intent: MaxCoolIntent(),
                    phrases: ["Max cool on \(.applicationName)"],
                    shortTitle: "Max Cool", systemImageName: "thermometer.snowflake")
        AppShortcut(intent: GetACStatusIntent(),
                    phrases: ["\(.applicationName) status", "What is \(.applicationName) set to"],
                    shortTitle: "Status", systemImageName: "info.circle")
    }
}
