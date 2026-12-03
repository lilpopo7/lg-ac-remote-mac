import SwiftUI

struct PopoverView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var scheme
    @Namespace private var selection
    @State private var jetMinutes = AppConfig.defaultJetMinutes
    @State private var showEnergy = CommandLine.arguments.contains("--show-energy")

    private let accent = LinearGradient(colors: [Color(red: 0.22, green: 0.52, blue: 1.0), Color(red: 0.12, green: 0.74, blue: 1.0)],
                                        startPoint: .topLeading, endPoint: .bottomTrailing)
    private let jetBlue = Color(red: 0.05, green: 0.52, blue: 1.0)

    var body: some View {
        VStack(spacing: 14) {
            header
            if let s = model.state {
                if !s.online {
                    offline
                } else {
                    hero(s)
                    dial(s)
                    GlassEffectContainer(spacing: 10) {
                        VStack(spacing: 10) {
                            if s.isOn {
                                HStack(spacing: 10) {
                                    modeTile(s)
                                    fanTile(s)
                                }
                            }
                            jetTile(s)
                            HStack(spacing: 10) {
                                statTile(title: "Room temperature", symbol: "thermometer.medium",
                                         symbolColor: TemperaturePalette.color(for: s.roomTemp ?? 24),
                                         value: s.roomTemp.map(Self.celsius) ?? "–",
                                         detail: roomDetail(s))
                                powerTile(s)
                            }
                            .fixedSize(horizontal: false, vertical: true)
                            if showEnergy {
                                EnergyCard(revision: model.energyRevision)
                                    .transition(.blurReplace.combined(with: .move(edge: .top)))
                            }
                            quickActions(s)
                        }
                    }
                }
            } else if model.errorMessage == nil {
                connecting
            }
            if let error = model.errorMessage { errorBanner(error) }
        }
        .padding(18)
        .frame(width: 360)
        .background { Backdrop(tint: backdropTint, dark: scheme == .dark) }
        .onAppear { model.popoverAppeared() }
        .onDisappear { model.popoverDisappeared() }
    }

    private var backdropTint: TemperaturePalette.RGB {
        guard let s = model.state, s.online, s.isOn else { return TemperaturePalette.off }
        return s.jet ? TemperaturePalette.jet : TemperaturePalette.rgb(for: model.displayTarget)
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(model.state?.alias ?? "AC Remote")
                    .font(.system(size: 14, weight: .semibold))
                Text(statusLine)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .contentTransition(.opacity)
            }
            Spacer(minLength: 8)
            GlassEffectContainer(spacing: 6) {
                HStack(spacing: 6) {
                    Button { Task { await model.refresh() } } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 12, weight: .semibold))
                            .symbolEffect(.rotate, isActive: model.isBusy)
                            .frame(width: 30, height: 30)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: Circle())
                    .help("Refresh")

                    settingsMenu

                    let on = model.isOn
                    Button { model.togglePower() } label: {
                        Image(systemName: "power")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(on ? Color.white : Color.primary)
                            .frame(width: 30, height: 30)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .glassOrFill(on, in: Circle())
                    .help(on ? "Turn off" : "Turn on")
                    .disabled(model.state?.online == false)
                }
            }
        }
    }

    private var settingsMenu: some View {
        @Bindable var model = model
        return Menu {
            Toggle("Click Sounds", isOn: $model.soundFeedback)
            Toggle("Launch at Login", isOn: Binding(get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) }))
            Divider()
            Button("Quit AC Remote") { NSApplication.shared.terminate(nil) }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 12, weight: .bold))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .tint(.primary)
        .frame(width: 30, height: 30)
        .glassEffect(.regular.interactive(), in: Circle())
        .help("Settings")
    }

    private var statusLine: String {
        guard let s = model.state else { return "Connecting…" }
        if !s.online { return "Offline" }
        var parts = [s.isOn ? (s.jet ? "Jet running" : "On") : "Off"]
        if s.usedFallbackAPI { parts.append("official API") }
        parts.append("updated \(s.updated.formatted(date: .omitted, time: .shortened))")
        return parts.joined(separator: " · ")
    }

    // MARK: Big temperature

    private func hero(_ s: ACState) -> some View {
        let t = model.displayTarget
        return VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 1) {
                Text(Self.number(t))
                    .font(.system(size: 66, weight: .medium))
                    .tracking(-1.5)
                    .contentTransition(.numericText(value: t))
                Text("°C")
                    .font(.system(size: 26, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .monospacedDigit()
            .foregroundStyle(s.isOn ? Color.primary : Color.secondary)
            .animation(.snappy(duration: 0.22), value: t)

            Text(heroSubtitle(s))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .contentTransition(.opacity)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private func heroSubtitle(_ s: ACState) -> String {
        guard s.isOn else { return "Off · turn on to change the temperature" }
        if s.jet { return "Jet · AC holds 18°C · move the dial to end it" }
        let mode = s.mode.map { "\($0.title) mode" } ?? "On"
        let fan = s.fan.map { $0 == .auto ? "Auto fan" : "Fan \($0.title)" } ?? ""
        let purify = s.airClean == true ? "Purifying" : ""
        return [mode, fan, purify].filter { !$0.isEmpty }.joined(separator: "  •  ")
    }

    // MARK: Dial

    private func dial(_ s: ACState) -> some View {
        HStack(spacing: 6) {
            stepButton("minus", help: "Cooler (1°)") { model.stepTarget(-1) }
            TemperatureRuler(value: model.displayTarget,
                             enabled: s.isOn,
                             onPreview: { model.previewTarget($0) },
                             onCommit: { model.commitTarget($0) })
            stepButton("plus", help: "Warmer (1°)") { model.stepTarget(1) }
                .showcaseTarget("plus")
        }
        .disabled(!s.isOn)
    }

    private func stepButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .bold))
                .frame(width: 32, height: 32)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: Circle())
        .buttonRepeatBehavior(.enabled)
        .help(help)
    }

    // MARK: Tiles

    private func tile<Content: View>(_ title: String, value: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 4) {
                Text(title).foregroundStyle(.secondary)
                Spacer(minLength: 2)
                Text(value).fontWeight(.semibold).contentTransition(.opacity)
            }
            .font(.system(size: 11))
            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func modeTile(_ s: ACState) -> some View {
        tile("Mode", value: s.jet ? "Jet" : (s.mode?.title ?? "–")) {
            HStack(spacing: 5) {
                ForEach(ACMode.allCases) { mode in
                    let selected = !s.jet && s.mode == mode
                    Button { model.setMode(mode) } label: {
                        Image(systemName: mode.symbol)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(selected ? Color.white : Color.primary)
                            .frame(width: 28, height: 28)
                            .background {
                                if selected {
                                    Circle().fill(accent).matchedGeometryEffect(id: "mode", in: selection)
                                }
                            }
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help(mode.title)
                    .showcaseTarget("mode.\(mode.title)")
                }
            }
            .animation(.spring(response: 0.35, dampingFraction: 0.75), value: s.modeRaw)
        }
    }

    private func fanTile(_ s: ACState) -> some View {
        let speeds: [FanSpeed] = [.one, .two, .three, .four, .five]
        let level = s.jet ? 6 : (speeds.firstIndex(of: s.fan ?? .auto).map { $0 + 1 } ?? 0)
        let value = s.jet ? "Jet" : (s.fan == .auto ? "Auto" : "Speed \(s.fan?.title ?? "–")")
        return tile("Fan", value: value) {
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(Array(speeds.enumerated()), id: \.offset) { i, speed in
                    let lit = i + 1 <= level
                    Button { model.setFan(speed) } label: {
                        Capsule()
                            .fill(lit ? AnyShapeStyle(s.jet ? AnyShapeStyle(jetBlue) : AnyShapeStyle(accent))
                                      : AnyShapeStyle(Color.primary.opacity(0.13)))
                            .frame(width: 7, height: 9 + CGFloat(i) * 4.5)
                            .frame(width: 13, height: 28, alignment: .bottom)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(speed.longTitle)
                    .showcaseTarget("fan.\(i + 1)")
                }
                Spacer(minLength: 2)
                let auto = !s.jet && s.fan == .auto
                Button { model.setFan(.auto) } label: {
                    Text("Auto")
                        .font(.system(size: 10.5, weight: .semibold))
                        .fixedSize()
                        .foregroundStyle(auto ? Color.white : Color.primary)
                        .padding(.horizontal, 8)
                        .frame(height: 24)
                        .background(Capsule().fill(auto ? AnyShapeStyle(accent) : AnyShapeStyle(Color.primary.opacity(0.08))))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            .animation(.spring(response: 0.3, dampingFraction: 0.8), value: level)
        }
    }

    @ViewBuilder
    private func jetTile(_ s: ACState) -> some View {
        let active = s.isOn && s.jet
        HStack(spacing: 12) {
            Image(systemName: "wind")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(active ? Color.white : jetBlue)
                .symbolEffect(.breathe, isActive: active)
                .frame(width: 38, height: 38)
                .background(Circle().fill(active ? Color.white.opacity(0.22) : jetBlue.opacity(0.12)))

            VStack(alignment: .leading, spacing: 2) {
                if active, let session = model.jetSession {
                    HStack(spacing: 4) {
                        Text("Jet")
                        Text(timerInterval: Date.now...max(session.endsAt, .now), countsDown: true)
                            .monospacedDigit()
                    }
                    .font(.system(size: 13, weight: .semibold))
                    Text("Then back to \(session.restoreDescription)")
                        .font(.system(size: 11))
                        .opacity(0.85)
                } else if active {
                    Text("Jet is on").font(.system(size: 13, weight: .semibold))
                    Text("Started elsewhere · Stop goes back to 24°").font(.system(size: 11)).opacity(0.85)
                } else {
                    Text("Jet").font(.system(size: 13, weight: .semibold))
                    Text("Strongest fan, then \(s.isOn ? s.targetTemp.tempString : "your settings")")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 4)

            if active {
                Button { model.stopJet() } label: {
                    Text("Stop")
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 14)
                        .frame(height: 28)
                        .background(Capsule().fill(Color.white.opacity(0.24)))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .showcaseTarget("jet.stop")
            } else {
                Menu {
                    ForEach([10, 20, 30, 45, 60, 90], id: \.self) { m in
                        Button("\(m) minutes") { jetMinutes = m }
                    }
                } label: {
                    Text("\(jetMinutes) min")
                }
                .menuStyle(.borderlessButton)
                .font(.system(size: 11, weight: .medium))
                .tint(.secondary)
                .fixedSize()
                .help("How long Jet runs")

                Button { model.startJet(minutes: jetMinutes) } label: {
                    Text("Start")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .frame(height: 28)
                        .background(Capsule().fill(jetBlue))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("Start Jet for \(jetMinutes) minutes")
                .showcaseTarget("jet.start")
            }
        }
        .padding(12)
        .foregroundStyle(active ? Color.white : Color.primary)
        .glassOrFill(active, in: RoundedRectangle(cornerRadius: 22, style: .continuous), interactive: false)
        .animation(.smooth, value: active)
    }

    private func statTile(title: String, symbol: String, symbolColor: Color, value: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: symbol).foregroundStyle(symbolColor)
                Text(title).foregroundStyle(.secondary)
            }
            .font(.system(size: 11, weight: .medium))
            Text(value)
                .font(.system(size: 22, weight: .semibold))
                .monospacedDigit()
                .contentTransition(.numericText())
            Text(detail)
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    /// Live power draw, how fresh it is, and today's estimated energy. Click for the history.
    private func powerTile(_ s: ACState) -> some View {
        Button {
            TickFeedback.shared.tap()
            withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { showEnergy.toggle() }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: "bolt.fill").foregroundStyle(.orange)
                    Text("Power draw").foregroundStyle(.secondary)
                    Spacer(minLength: 2)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(showEnergy ? 180 : 0))
                }
                .font(.system(size: 11, weight: .medium))
                Text(s.isOn ? (s.powerWatts.map(Self.kilowatts) ?? "–") : "Off")
                    .font(.system(size: 22, weight: .semibold))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                VStack(alignment: .leading, spacing: 1) {
                    Text("≈ \(EnergyCard.kWh(model.energyToday.kWh)) kWh today")
                        .foregroundStyle(.secondary)
                    Text("Updated \(s.updated, style: .relative) ago")
                        .foregroundStyle(.tertiary)
                }
                .font(.system(size: 10.5))
                .lineLimit(1)
            }
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .help(showEnergy ? "Hide energy history" : "Show energy history")
    }

    private func roomDetail(_ s: ACState) -> String {
        guard let room = s.roomTemp else { return "No reading" }
        guard s.isOn, !s.jet else { return "Indoor" }
        let diff = room - model.displayTarget
        if abs(diff) < 0.5 { return "At your setting" }
        return diff > 0 ? "\(Self.number(diff))° above setting" : "\(Self.number(-diff))° below setting"
    }

    // MARK: Quick actions

    @ViewBuilder
    private func quickActions(_ s: ACState) -> some View {
        if s.isOn {
            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow {
                    pill("Max cool", symbol: "thermometer.snowflake", help: "Cool mode, 16°C, fan 5") { model.maxCool() }
                    pill("Quiet", symbol: "moon.zzz", selected: s.fan == .one && !s.jet, help: "Fan speed 1") { model.setFan(.one) }
                    pill("Purify", symbol: "aqi.medium", selected: s.airClean == true,
                         help: s.airClean == true ? "Air purification is on (click to turn off)" : "Air purification (ionizer)") {
                        model.setAirClean(!(s.airClean ?? false))
                    }
                    .showcaseTarget("purify")
                }
                GridRow {
                    swingPill(s)
                    timerPill("Sleep", symbol: "bed.double", current: s.sleepTimerMinutes) { model.setSleepTimer($0) }
                    timerPill("Off in", symbol: "timer", current: s.offTimerMinutes) { model.setOffTimer($0) }
                }
            }
        } else {
            HStack(spacing: 8) {
                pill("Max cool", symbol: "thermometer.snowflake", help: "Turn on: Cool, 16°C, fan 5") { model.maxCool() }
                timerPill("On in", symbol: "timer", current: s.onTimerMinutes) { model.setOnTimer($0) }
            }
        }
    }

    /// One pill for both swing directions.
    private func swingPill(_ s: ACState) -> some View {
        let upDown = s.swingUpDown == true, leftRight = s.swingLeftRight == true
        let active = upDown || leftRight
        let title = upDown && leftRight ? "Swing ↕↔" : upDown ? "Swing ↕" : leftRight ? "Swing ↔" : "Swing"
        return Menu {
            Toggle("Up and Down", isOn: Binding(get: { upDown }, set: { model.setSwing(upDown: $0) }))
            Toggle("Side to Side", isOn: Binding(get: { leftRight }, set: { model.setSwing(leftRight: $0) }))
        } label: {
            Label(title, systemImage: "fan.oscillation")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .font(.system(size: 11.5, weight: .medium))
        .tint(active ? .white : .primary)
        .frame(maxWidth: .infinity, minHeight: 32)
        .glassOrFill(active, in: Capsule())
        .help("Swing the louvres up and down and/or side to side")
    }

    private func pill(_ title: String, symbol: String, selected: Bool = false, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.system(size: 11.5, weight: .medium))
                .lineLimit(1)
                .foregroundStyle(selected ? Color.white : Color.primary)
                .frame(maxWidth: .infinity, minHeight: 32)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .glassOrFill(selected, in: Capsule())
        .help(help)
    }

    private func timerPill(_ title: String, symbol: String, current: Int?, set: @escaping (Int?) -> Void) -> some View {
        let active = current != nil
        return Menu {
            ForEach([30, 60, 120, 180, 240, 360, 480], id: \.self) { m in
                Button(Self.duration(m)) { set(m) }
            }
            if active {
                Divider()
                Button("Cancel Timer") { set(nil) }
            }
        } label: {
            Label(current.map { $0 > 0 ? "\(title) \(Self.duration($0))" : title } ?? title, systemImage: symbol)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .font(.system(size: 11.5, weight: .medium))
        .tint(active ? .white : .primary)
        .frame(maxWidth: .infinity, minHeight: 32)
        .glassOrFill(active, in: Capsule())
        .help(active ? "\(title): tap to change or cancel" : "\(title) timer")
    }

    // MARK: Other states

    private var offline: some View {
        VStack(spacing: 8) {
            Image(systemName: "wifi.slash").font(.system(size: 26, weight: .medium)).foregroundStyle(.secondary)
            Text("The AC isn't connected to LG right now.").font(.callout).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 140)
    }

    private var connecting: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text("Connecting to LG…").foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 140)
    }

    private func errorBanner(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.triangle.fill")
            .font(.system(size: 11.5))
            .foregroundStyle(.orange)
            .fixedSize(horizontal: false, vertical: true)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(.regular.tint(.orange.opacity(0.18)), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: Formatting

    /// "24" or "24.5"
    static func number(_ t: Double) -> String {
        let r = (t * 2).rounded() / 2
        return r == r.rounded() ? "\(Int(r))" : String(format: "%.1f", r)
    }

    static func celsius(_ t: Double) -> String { "\(number(t))°C" }

    static func kilowatts(_ watts: Int) -> String {
        watts >= 1000 ? String(format: "%.2f kW", Double(watts) / 1000) : "\(watts) W"
    }

    static func duration(_ minutes: Int) -> String {
        let h = minutes / 60, m = minutes % 60
        if h == 0 { return "\(m) min" }
        return m == 0 ? "\(h) h" : "\(h) h \(m)"
    }
}

/// Soft colour wash behind the glass: follows the dial (blue when cold, peach when warm), cyan in Jet, grey when off.
private struct Backdrop: View {
    let tint: TemperaturePalette.RGB
    let dark: Bool

    var body: some View {
        let base = dark ? TemperaturePalette.RGB(r: 0.07, g: 0.075, b: 0.09) : TemperaturePalette.RGB(r: 0.975, g: 0.978, b: 0.985)
        let strong = base.mix(tint, dark ? 0.42 : 0.32).color
        let soft = base.mix(tint, dark ? 0.20 : 0.13).color
        let plain = base.color
        MeshGradient(width: 3, height: 3,
                     points: [[0, 0], [0.5, 0], [1, 0],
                              [0, 0.5], [0.6, 0.42], [1, 0.5],
                              [0, 1], [0.5, 1], [1, 1]],
                     colors: [strong, soft, plain,
                              soft, plain, soft,
                              plain, soft, strong])
            .animation(.easeInOut(duration: 0.6), value: tint)
            .ignoresSafeArea()
    }
}

private extension View {
    /// Liquid Glass normally; a solid blue fill when the control is on/selected
    /// (tinted glass reads as grey on a light backdrop).
    @ViewBuilder
    func glassOrFill<S: Shape>(_ active: Bool, in shape: S, interactive: Bool = true) -> some View {
        if active {
            background(shape.fill(LinearGradient(colors: [Color(red: 0.05, green: 0.47, blue: 1.0), Color(red: 0.12, green: 0.68, blue: 1.0)],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing)))
        } else {
            glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
        }
    }
}
