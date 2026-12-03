import WidgetKit
import SwiftUI
import AppIntents

@main
struct ACWidgetBundle: WidgetBundle {
    var body: some Widget {
        ACControlWidget()
    }
}

struct ACControlWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ACControlWidget", provider: ACProvider()) { entry in
            ACWidgetView(entry: entry)
        }
        .configurationDisplayName("AC Remote")
        .description("Jet, power and temperature for your LG air conditioner.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

// MARK: - Timeline

struct ACEntry: TimelineEntry {
    let date: Date
    let state: ACState?
    let jet: JetSession?
    let problem: String?
}

struct ACProvider: TimelineProvider {
    func placeholder(in context: Context) -> ACEntry {
        ACEntry(date: .now, state: .placeholder, jet: nil, problem: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (ACEntry) -> Void) {
        let store = SharedStore.shared
        completion(ACEntry(date: .now, state: store.lastState ?? .placeholder, jet: store.jetSession, problem: nil))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ACEntry>) -> Void) {
        Task {
            // Backup for the menu bar app: put settings back if a timed Jet run is over.
            await ACService.shared.checkJetSession()
            var state: ACState?
            var problem: String?
            do {
                state = try await ACService.shared.currentState(maxAge: 60)
            } catch {
                state = SharedStore.shared.lastState
                problem = error.localizedDescription
            }
            let jet = SharedStore.shared.jetSession
            var next = Date().addingTimeInterval(15 * 60)
            if let jet, jet.endsAt > .now { next = min(next, jet.endsAt.addingTimeInterval(5)) }
            completion(Timeline(entries: [ACEntry(date: .now, state: state, jet: jet, problem: problem)], policy: .after(next)))
        }
    }
}

// MARK: - Views

struct ACWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var scheme
    let entry: ACEntry

    private var state: ACState? { entry.state }
    private var isOn: Bool { state?.isOn == true }
    private var jetOn: Bool { isOn && state?.jet == true }

    private let jetBlue = Color(red: 0.05, green: 0.52, blue: 1.0)

    var body: some View {
        Group {
            if let state {
                switch family {
                case .systemMedium: medium(state)
                default: small(state)
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Label("AC Remote", systemImage: "air.conditioner.horizontal").font(.headline)
                    Text(entry.problem ?? "Open AC Remote from the menu bar once to finish setup.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .containerBackground(for: .widget) { background }
        .foregroundStyle(jetOn ? Color.white : Color.primary)
    }

    /// The same colour wash as the popover: follows the set temperature; deep blue in Jet; grey when off.
    @ViewBuilder
    private var background: some View {
        if jetOn {
            LinearGradient(colors: [Color(red: 0.04, green: 0.40, blue: 0.98), Color(red: 0.10, green: 0.72, blue: 1.0)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        } else {
            let dark = scheme == .dark
            let base = dark ? TemperaturePalette.RGB(r: 0.08, g: 0.085, b: 0.10) : TemperaturePalette.RGB(r: 0.98, g: 0.982, b: 0.99)
            let tint = isOn ? TemperaturePalette.rgb(for: state?.targetTemp ?? 24) : TemperaturePalette.off
            LinearGradient(colors: [base.mix(tint, dark ? 0.38 : 0.30).color, base.color, base.mix(tint, dark ? 0.16 : 0.12).color],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }

    // MARK: Small: title + power, big temperature, room, [−] [Jet] [+]

    private func small(_ s: ACState) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .top) {
                titleBlock(s)
                Spacer(minLength: 4)
                powerButton(size: 26)
            }
            Spacer(minLength: 0)
            bigTemperature(s, size: 36)
            Text(subline(s, short: true))
                .font(.system(size: 10.5, weight: .medium))
                .opacity(0.65)
                .lineLimit(1)
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                circleButton("minus", intent: TemperatureDownIntent())
                jetButton(compact: true)
                circleButton("plus", intent: TemperatureUpIntent())
            }
        }
    }

    // MARK: Medium: title + power / big temperature + Jet & Max cool / [−] tap-to-set colour bar [+]

    private func medium(_ s: ACState) -> some View {
        VStack(spacing: 6) {
            HStack(alignment: .center) {
                titleBlock(s)
                Spacer(minLength: 4)
                powerButton(size: 26)
            }
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 0) {
                    bigTemperature(s, size: 38)
                    Text(subline(s, short: false))
                        .font(.system(size: 10.5, weight: .medium))
                        .opacity(0.65)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                VStack(spacing: 6) {
                    jetButton(compact: false)
                    capsuleButton("Max cool", symbol: "thermometer.snowflake", intent: MaxCoolIntent())
                }
                .frame(width: 108)
            }
            HStack(spacing: 8) {
                circleButton("minus", intent: TemperatureDownIntent())
                temperatureBar(s)
                circleButton("plus", intent: TemperatureUpIntent())
            }
        }
    }

    // MARK: Pieces

    private func titleBlock(_ s: ACState) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(s.alias).font(.system(size: 12, weight: .semibold)).lineLimit(1)
            Text(statusText(s)).font(.system(size: 10)).opacity(0.65).lineLimit(1)
        }
    }

    private func statusText(_ s: ACState) -> String {
        if !s.online { return "Offline" }
        if !s.isOn { return "Off" }
        if s.jet { return "Jet running" }
        return s.mode.map { "\($0.title) mode" } ?? "On"
    }

    private func subline(_ s: ACState, short: Bool) -> String {
        if jetOn, let jet = entry.jet { return "Then \(jet.restoreDescription)" }
        let room = s.roomTemp.map { "Room \($0.tempString)" }
        if !s.isOn { return room ?? "Off" }
        if short { return room ?? "" }
        let fan = s.fan.map { $0 == .auto ? "Auto fan" : "Fan \($0.title)" }
        return [room, fan].compactMap { $0 }.joined(separator: " • ")
    }

    @ViewBuilder
    private func bigTemperature(_ s: ACState, size: CGFloat) -> some View {
        if jetOn, let jet = entry.jet, jet.endsAt > .now {
            VStack(alignment: .leading, spacing: -2) {
                Text("JET").font(.system(size: 10, weight: .heavy)).opacity(0.8)
                Text(timerInterval: Date.now...jet.endsAt, countsDown: true)
                    .font(.system(size: size * 0.78, weight: .semibold))
                    .monospacedDigit()
            }
        } else if jetOn {
            Text("Jet").font(.system(size: size, weight: .semibold))
        } else if !s.isOn {
            Text("Off").font(.system(size: size, weight: .medium)).opacity(0.45)
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 1) {
                Text(s.targetTemp.tempNumber)
                    .font(.system(size: size, weight: .medium))
                    .tracking(-1)
                Text("°C")
                    .font(.system(size: size * 0.42, weight: .medium))
                    .opacity(0.55)
            }
            .monospacedDigit()
        }
    }

    /// The reference's blue→orange bar with a white knob. Tap anywhere along it to jump to that temperature.
    private func temperatureBar(_ s: ACState) -> some View {
        let span = AppConfig.maxTemp - AppConfig.minTemp
        let fraction = (min(AppConfig.maxTemp, max(AppConfig.minTemp, s.targetTemp)) - AppConfig.minTemp) / span
        let degrees = Array(Int(AppConfig.minTemp)...Int(AppConfig.maxTemp))
        return GeometryReader { geo in
            let knob: CGFloat = 16
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(LinearGradient(gradient: TemperaturePalette.gradient, startPoint: .leading, endPoint: .trailing))
                    .frame(height: 6)
                    .opacity(isOn ? 1 : 0.35)
                if isOn {
                    Circle()
                        .fill(Color.white)
                        .frame(width: knob, height: knob)
                        .shadow(color: .black.opacity(0.25), radius: 1.5, y: 0.5)
                        .offset(x: CGFloat(fraction) * (geo.size.width - knob))
                    HStack(spacing: 0) {
                        ForEach(degrees, id: \.self) { t in
                            Button(intent: SetTemperatureIntent(temperature: Double(t))) {
                                Color.clear
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .frame(height: 26)
    }

    private var fill: Color {
        jetOn ? Color.white.opacity(0.22) : (scheme == .dark ? Color.white.opacity(0.10) : Color.white.opacity(0.75))
    }

    private func powerButton(size: CGFloat) -> some View {
        Button(intent: TogglePowerIntent()) {
            Image(systemName: "power")
                .font(.system(size: size * 0.42, weight: .bold))
                .frame(width: size, height: size)
                .foregroundStyle(isOn && !jetOn ? Color.white : (jetOn ? Color.white : Color.primary))
                .background(Circle().fill(isOn ? (jetOn ? Color.white.opacity(0.25) : jetBlue) : fill))
        }
        .buttonStyle(.plain)
    }

    private func circleButton(_ symbol: String, intent: some AppIntent) -> some View {
        Button(intent: intent) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .bold))
                .frame(width: 28, height: 28)
                .background(Circle().fill(fill))
        }
        .buttonStyle(.plain)
    }

    private func capsuleButton(_ title: String, symbol: String, intent: some AppIntent) -> some View {
        Button(intent: intent) {
            HStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 10.5, weight: .bold))
                Text(title).font(.system(size: 11, weight: .semibold)).lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 28)
            .background(Capsule().fill(fill))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func jetButton(compact: Bool) -> some View {
        if jetOn {
            Button(intent: StopJetIntent()) {
                HStack(spacing: 4) {
                    Image(systemName: "stop.fill").font(.system(size: 9, weight: .bold))
                    Text(compact ? "Stop" : "Stop Jet").font(.system(size: 11, weight: .semibold))
                }
                .frame(maxWidth: .infinity, minHeight: 28)
                .background(Capsule().fill(Color.white.opacity(0.28)))
            }
            .buttonStyle(.plain)
        } else {
            Button(intent: StartJetIntent()) {
                HStack(spacing: 4) {
                    Image(systemName: "wind").font(.system(size: 11, weight: .bold))
                    Text(compact ? "Jet" : "Jet 30 min").font(.system(size: 11, weight: .semibold))
                }
                .frame(maxWidth: .infinity, minHeight: 28)
                .foregroundStyle(Color.white)
                .background(Capsule().fill(LinearGradient(colors: [jetBlue, Color(red: 0.1, green: 0.72, blue: 1.0)],
                                                          startPoint: .leading, endPoint: .trailing)))
            }
            .buttonStyle(.plain)
        }
    }
}
