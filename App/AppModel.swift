import SwiftUI
import ServiceManagement

@MainActor
@Observable
final class AppModel {
    var state: ACState? = SharedStore.shared.lastState
    var jetSession: JetSession? = SharedStore.shared.jetSession
    var isBusy = false
    var errorMessage: String?
    /// The temperature you've picked that hasn't been confirmed by LG yet. Shown instead of the AC's value.
    var pendingTarget: Double?
    var launchAtLogin = SMAppService.mainApp.status == .enabled
    var soundFeedback = TickFeedback.shared.soundEnabled {
        didSet { TickFeedback.shared.soundEnabled = soundFeedback }
    }

    private var popoverVisible = false
    private var lastRefresh = Date.distantPast
    private var loopTask: Task<Void, Never>?
    private var commitTask: Task<Void, Never>?
    private var followUpTask: Task<Void, Never>?
    private var actionsRunning = 0

    init() {
        loopTask = Task { [weak self] in
            // Read credentials once up front (macOS may ask to allow Keychain access the first time).
            await Task.detached { CredentialStore.syncSharedCopies() }.value
            await self?.refresh()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))
                guard let self else { return }
                if await ACService.shared.checkJetSession() { self.syncFromStore() }
                self.syncFromStore()
                // While the AC runs, read every 2 minutes even when hidden, so the energy estimate stays accurate.
                // During a Jet run, every 30 s, so the AC's own ~30-minute Jet cut-off is caught quickly.
                let jetRunning = self.jetSession.map { $0.endsAt > .now } ?? false
                let interval: TimeInterval = self.popoverVisible || jetRunning ? 30 : (self.isOn ? 120 : 300)
                if Date().timeIntervalSince(self.lastRefresh) > interval {
                    await self.refresh()
                    if jetRunning, await ACService.shared.maintainJetSession() { self.syncFromStore() }
                }
            }
        }
    }

    /// Energy used since midnight (estimated from the logged readings).
    var energyToday = EnergyLog.Summary()
    /// Bumps whenever a new reading is logged, so the history chart redraws.
    var energyRevision = 0

    func updateEnergy() {
        let start = Calendar.current.startOfDay(for: .now)
        energyToday = EnergyLog.shared.summary(in: DateInterval(start: start, end: .now))
        energyRevision += 1
    }

    // MARK: Display helpers

    /// What the dial and the big number show.
    var displayTarget: Double { pendingTarget ?? state?.targetTemp ?? 24 }

    var isOn: Bool { state?.isOn == true }
    var jetActive: Bool { isOn && state?.jet == true }

    // MARK: Lifecycle

    func popoverAppeared() {
        popoverVisible = true
        TickFeedback.shared.warmUp()
        syncFromStore()
        updateEnergy()
        if Date().timeIntervalSince(lastRefresh) > 10 { Task { await refresh() } }
    }

    func popoverDisappeared() { popoverVisible = false }

    /// Preview-window demo: shows sample data and never talks to LG.
    var demo = false

    func refresh() async {
        if demo { return }
        do {
            let s = try await ACService.shared.refresh()
            withAnimation(.smooth) { state = s }
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
        jetSession = SharedStore.shared.jetSession
        lastRefresh = .now
        updateEnergy()
    }

    /// Picks up changes made by the widget.
    func syncFromStore() {
        if demo { return }
        let store = SharedStore.shared
        if let s = store.lastState, s.updated > (state?.updated ?? .distantPast) {
            withAnimation(.smooth) { state = s }
        }
        jetSession = store.jetSession
    }

    // MARK: Actions

    /// Shows `local` immediately, then runs the command. On failure the last known state comes back.
    private func run(local: ((inout ACState) -> Void)? = nil,
                     _ operation: @escaping @Sendable () async throws -> ACState) {
        if let local, var s = state {
            local(&s)
            withAnimation(.snappy) { state = s }
        }
        if demo { return }
        actionsRunning += 1
        isBusy = true
        errorMessage = nil
        Task {
            do {
                let s = try await operation()
                withAnimation(.snappy) { state = s }
            } catch {
                errorMessage = error.localizedDescription
                withAnimation(.snappy) { state = SharedStore.shared.lastState ?? state }
            }
            jetSession = SharedStore.shared.jetSession
            actionsRunning -= 1
            isBusy = actionsRunning > 0
            scheduleConfirmingRefresh()
        }
    }

    /// LG applies commands within a few seconds; read back to confirm what the AC actually did.
    private func scheduleConfirmingRefresh() {
        followUpTask?.cancel()
        followUpTask = Task {
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled, actionsRunning == 0 else { return }
            await refresh()
        }
    }

    func togglePower() {
        let on = !isOn
        TickFeedback.shared.tap()
        run(local: { $0.isOn = on; if !on { $0.jet = false } }) { try await ACService.shared.setPower(on) }
        if !on { jetSession = nil }
    }

    func setMode(_ mode: ACMode) {
        guard state?.modeRaw != mode.rawValue || state?.jet == true else { return }
        TickFeedback.shared.tap()
        jetSession = nil
        run(local: { $0.modeRaw = mode.rawValue; $0.jet = false }) { try await ACService.shared.setMode(mode) }
    }

    func setFan(_ fan: FanSpeed) {
        guard state?.fanRaw != fan.rawValue || state?.jet == true else { return }
        TickFeedback.shared.tap()
        if let session = jetSession, jetActive {
            // Leaving Jet: previous temperature comes back with the new fan speed.
            run(local: { $0.jet = false; $0.targetTemp = session.previousTarget; $0.fanRaw = fan.rawValue }) {
                try await ACService.shared.setFan(fan)
            }
            jetSession = nil
        } else {
            run(local: { $0.fanRaw = fan.rawValue; $0.jet = false }) { try await ACService.shared.setFan(fan) }
        }
    }

    func startJet(minutes: Int) {
        TickFeedback.shared.tap()
        if let s = state, !jetActive {
            // Shown right away; replaced by the real session once the AC confirms.
            jetSession = JetSession(startedAt: .now, endsAt: .now.addingTimeInterval(TimeInterval(minutes * 60)),
                                    previousModeRaw: s.modeRaw, previousTarget: s.targetTemp, previousFanRaw: s.fanRaw)
        }
        pendingTarget = nil
        run(local: { $0.isOn = true; $0.modeRaw = ACMode.cool.rawValue; $0.jet = true; $0.targetTemp = AppConfig.jetTemperature }) {
            try await ACService.shared.startJet(minutes: minutes)
        }
    }

    func stopJet() {
        TickFeedback.shared.tap()
        let session = jetSession
        run(local: {
            $0.jet = false
            if let session {
                $0.targetTemp = session.previousTarget; $0.modeRaw = session.previousModeRaw; $0.fanRaw = session.previousFanRaw
            }
        }) { try await ACService.shared.stopJet() }
        jetSession = nil   // after the state change, so the Jet tile never shows an in-between "Jet is on"
    }

    func maxCool() {
        TickFeedback.shared.tap()
        pendingTarget = nil
        jetSession = nil
        run(local: {
            $0.isOn = true; $0.modeRaw = ACMode.cool.rawValue; $0.jet = false
            $0.targetTemp = AppConfig.minTemp; $0.fanRaw = FanSpeed.five.rawValue
        }) { try await ACService.shared.maxCool() }
    }

    func setSwing(upDown: Bool? = nil, leftRight: Bool? = nil) {
        TickFeedback.shared.tap()
        run(local: {
            if let upDown { $0.swingUpDown = upDown }
            if let leftRight { $0.swingLeftRight = leftRight }
        }) { try await ACService.shared.setSwing(upDown: upDown, leftRight: leftRight) }
    }

    func setAirClean(_ on: Bool) {
        TickFeedback.shared.tap()
        run(local: { $0.airClean = on }) { try await ACService.shared.setAirClean(on) }
    }

    func setSleepTimer(_ minutes: Int?) {
        run(local: { $0.sleepTimerMinutes = minutes }) { try await ACService.shared.setSleepTimer(minutes: minutes) }
    }
    func setOffTimer(_ minutes: Int?) {
        run(local: { $0.offTimerMinutes = minutes }) { try await ACService.shared.setOffTimer(minutes: minutes) }
    }
    func setOnTimer(_ minutes: Int?) {
        run(local: { $0.onTimerMinutes = minutes }) { try await ACService.shared.setOnTimer(minutes: minutes) }
    }

    // MARK: Temperature

    /// The dial is moving: show the value, but don't send yet.
    func previewTarget(_ t: Double) {
        commitTask?.cancel()
        withAnimation(.snappy) { pendingTarget = ACService.clampTemp(t) }
    }

    /// The dial came to rest (or a +/- tap): send shortly, so a burst of changes becomes one command.
    func commitTarget(_ t: Double, after delay: Duration = .milliseconds(150)) {
        let target = ACService.clampTemp(t)
        withAnimation(.snappy) { pendingTarget = target }
        commitTask?.cancel()
        commitTask = Task {
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            if demo {
                state?.targetTemp = target; state?.jet = false; pendingTarget = nil
                return
            }
            if target == state?.targetTemp, state?.jet != true {   // nothing to change
                pendingTarget = nil
                return
            }
            if jetActive {
                // Changing the temperature ends Jet: show that right away, together with dropping the session.
                withAnimation(.snappy) {
                    state?.jet = false
                    state?.targetTemp = target
                    jetSession = nil
                }
            }
            actionsRunning += 1
            isBusy = true
            errorMessage = nil
            do {
                let s = try await ACService.shared.setTarget(target)
                withAnimation(.snappy) { state = s }
            } catch {
                errorMessage = error.localizedDescription
                state = SharedStore.shared.lastState ?? state
            }
            if pendingTarget == target { pendingTarget = nil }   // a newer pick stays on screen
            jetSession = SharedStore.shared.jetSession
            actionsRunning -= 1
            isBusy = actionsRunning > 0
            scheduleConfirmingRefresh()
        }
    }

    /// +/- buttons: to the next whole degree. Every tap counts, however fast.
    func stepTarget(_ delta: Double) {
        let current = displayTarget
        let next = ACService.step(current, by: delta)
        guard next != current else { TickFeedback.shared.edge(); return }
        TickFeedback.shared.tick(major: true)
        commitTarget(next, after: .milliseconds(450))
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            errorMessage = "Couldn't change Launch at Login: \(error.localizedDescription)"
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }
}
