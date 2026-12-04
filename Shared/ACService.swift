import Foundation
import WidgetKit

/// High-level AC control shared by the menu bar app, the widget and App Intents.
///
/// What we know about this AC (tested live):
/// - Fan speeds 1–5 are v2 `windStrength` 2–6; 7 (POWER) is accepted by LG's server but ignored by the AC.
/// - Jet (`airState.wMode.jet = 1`, Cool mode only) is the only fan faster than speed 5. It pins the target to 18 °C,
///   and ANY target-temperature change ends Jet immediately.
/// - Half degrees (e.g. 24.5) are accepted.
///
/// Every control updates the saved state *before* talking to LG, so the app and widget show the change at once
/// and a second tap builds on the first (4 quick taps = 4 steps). Temperature sends are coalesced: while one is
/// on its way, newer picks just replace the value that gets sent next.
actor ACService {
    static let shared = ACService()

    private let v2 = ThinQV2Client()
    private let official = ThinQConnectClient()
    private let store = SharedStore.shared

    /// Newest temperature asked for that LG hasn't confirmed yet.
    private var desiredTarget: Double?
    /// The AC's temperature before the current burst of picks, to put back if sending fails.
    private var targetBeforeEdits: Double?
    private var targetSending = false
    /// True while Jet is being undone (target, then mode, then fan).
    private var restoring = false
    private var queuedFan: FanSpeed?

    // MARK: - Reading

    /// Cached state if it is fresher than `maxAge` seconds, otherwise a fresh read.
    func currentState(maxAge: TimeInterval = 0) async throws -> ACState {
        if maxAge > 0, let s = store.lastState, Date().timeIntervalSince(s.updated) < maxAge { return s }
        return try await refresh()
    }

    @discardableResult
    func refresh() async throws -> ACState {
        let v2Task = Task { try await self.v2.snapshot() }
        let officialTask = Task { try await self.official.state() }
        let v2Result = await v2Task.result
        let officialResult = await officialTask.result

        var s = store.lastState ?? ACState()
        var gotSomething = false

        if case .success(let snap) = v2Result {
            gotSomething = true
            let v = snap.values
            s.online = snap.online
            if let alias = snap.alias, !alias.isEmpty { s.alias = alias }
            s.isOn = (v["airState.operation"] ?? 0) != 0
            if let m = v["airState.opMode"] { s.modeRaw = Int(m) }
            if let t = v["airState.tempState.target"] { s.targetTemp = t }
            s.roomTemp = v["airState.tempState.current"]
            if let f = v["airState.windStrength"] { s.fanRaw = Int(f) }
            s.jet = (v["airState.wMode.jet"] ?? 0) != 0
            s.airClean = v["airState.wMode.airClean"].map { $0 != 0 }
            s.powerWatts = s.isOn ? v["airState.energy.onCurrent"].map { Int($0) } : nil
            s.usedFallbackAPI = false
        }

        if case .success(let o) = officialResult {
            gotSomething = true
            let wind = o["windDirection"] as? [String: Any]
            s.swingUpDown = wind?["rotateUpDown"] as? Bool
            s.swingLeftRight = wind?["rotateLeftRight"] as? Bool
            let timer = o["timer"] as? [String: Any]
            s.offTimerMinutes = Self.minutes(timer, set: "relativeStopTimer", hour: "relativeHourToStop", minute: "relativeMinuteToStop")
            s.onTimerMinutes = Self.minutes(timer, set: "relativeStartTimer", hour: "relativeHourToStart", minute: "relativeMinuteToStart")
            s.sleepTimerMinutes = Self.minutes(o["sleepTimer"] as? [String: Any], set: "relativeStopTimer", hour: "relativeHourToStop", minute: "relativeMinuteToStop")
            s.filterUsedHours = ((o["filterInfo"] as? [String: Any])?["usedTime"] as? NSNumber)?.intValue

            if case .failure = v2Result {
                // Fallback: the official API has the basics but no Jet.
                s.usedFallbackAPI = true
                s.isOn = (o["operation"] as? [String: Any])?["airConOperationMode"] as? String == "POWER_ON"
                if let job = (o["airConJobMode"] as? [String: Any])?["currentJobMode"] as? String, let m = ACMode(officialName: job) { s.modeRaw = m.rawValue }
                let temp = o["temperature"] as? [String: Any]
                if let t = (temp?["targetTemperature"] as? NSNumber)?.doubleValue { s.targetTemp = t }
                s.roomTemp = (temp?["currentTemperature"] as? NSNumber)?.doubleValue
                if let w = (o["airFlow"] as? [String: Any])?["windStrength"] as? String, let f = FanSpeed(officialName: w) { s.fanRaw = f.rawValue }
            }
        }

        guard gotSomething else {
            if case .failure(let e) = v2Result { throw e }
            if case .failure(let e) = officialResult { throw e }
            throw ThinQError.badResponse("no data")
        }

        // LG can still report the old temperature for a few seconds after a change; keep what was picked.
        if let d = desiredTarget {
            s.targetTemp = d; s.jet = false
        } else if let r = store.recentTarget, r.isFresh {
            s.targetTemp = r.value; s.jet = false
        }

        s.updated = .now
        if !s.isOn, store.jetSession != nil { store.jetSession = nil }
        store.lastState = s
        // Energy history (menu bar app only): needs the v2 reading, which carries the power draw.
        if !AppConfig.isWidgetExtension, case .success = v2Result, s.online, !s.isOn || s.powerWatts != nil {
            EnergyLog.shared.record(watts: s.isOn ? (s.powerWatts ?? 0) : 0, at: s.updated)
        }
        if !AppConfig.isWidgetExtension { reloadWidgets() }   // the widget asked for this read itself
        return s
    }

    private static func minutes(_ dict: [String: Any]?, set: String, hour: String, minute: String) -> Int? {
        guard let dict, dict[set] as? String == "SET" else { return nil }
        let h = (dict[hour] as? NSNumber)?.intValue ?? 0
        let m = (dict[minute] as? NSNumber)?.intValue ?? 0
        return h * 60 + m
    }

    /// Saved state when there is one (it already includes your latest taps), otherwise a fresh read.
    private func knownState(maxAge: TimeInterval = .infinity) async throws -> ACState {
        if let s = store.lastState, Date().timeIntervalSince(s.updated) < maxAge { return s }
        return try await refresh()
    }

    // MARK: - Basic controls

    @discardableResult
    func setPower(_ on: Bool) async throws -> ACState {
        try await optimistic({ $0.isOn = on; if !on { $0.jet = false; $0.powerWatts = nil } }) {
            try await send(v2: [("airState.operation", on ? 1 : 0, "Operation")],
                           official: ["operation": ["airConOperationMode": on ? "POWER_ON" : "POWER_OFF"]])
            if !on { store.jetSession = nil }
        }
    }

    /// Uses the state you're looking at, so a double tap turns it off and on again rather than off twice.
    @discardableResult
    func togglePower() async throws -> ACState {
        let s = try await knownState()
        return try await setPower(!s.isOn)
    }

    @discardableResult
    func setMode(_ mode: ACMode) async throws -> ACState {
        try await optimistic({ $0.modeRaw = mode.rawValue; $0.jet = false }) {
            try await send(v2: [("airState.opMode", Double(mode.rawValue), "Set")],
                           official: ["airConJobMode": ["currentJobMode": mode.officialName]])
            store.jetSession = nil
        }
    }

    /// Any temperature change ends Jet on this AC, so a running Jet session is undone (mode and fan come back).
    @discardableResult
    func setTarget(_ temperature: Double) async throws -> ACState {
        let t = Self.clampTemp(temperature)
        let before = store.lastState ?? ACState()
        if desiredTarget == nil { targetBeforeEdits = before.targetTemp }
        desiredTarget = t
        store.recentTarget = RecentTarget(value: t, at: .now)
        let shown = applyLocally { $0.targetTemp = t; $0.jet = false }

        if restoring { return shown }                       // the running restore sends the newest value
        if let session = store.jetSession {
            return try await restore(session, current: before)
        }
        if before.jet && t == AppConfig.jetTemperature {
            try? await v2.control("airState.wMode.jet", 0)   // Jet already holds 18, so setting 18 wouldn't end it
            try await pause()
        }
        try await flushTarget()
        return store.lastState ?? shown
    }

    /// Steps from the newest picked value, so rapid taps add up. Whole-degree steps land on whole degrees
    /// (24.5 → 25 → 26). During Jet, steps start from the temperature you had before Jet.
    @discardableResult
    func adjustTarget(by delta: Double) async throws -> ACState {
        let base: Double
        if let d = desiredTarget {
            base = d
        } else if let r = store.recentTarget, r.isFresh {
            base = r.value
        } else {
            let s = try await knownState()
            base = (s.jet || store.jetSession != nil) ? (store.jetSession?.previousTarget ?? 24) : s.targetTemp
        }
        return try await setTarget(Self.step(base, by: delta))
    }

    static func step(_ base: Double, by delta: Double) -> Double {
        let raw = base + delta
        guard delta == delta.rounded() else { return clampTemp(raw) }
        return clampTemp(delta > 0 ? raw.rounded(.down) : raw.rounded(.up))
    }

    /// Sends `desiredTarget` until it stops changing. Only one of these runs at a time.
    private func flushTarget() async throws {
        guard !targetSending else { return }
        targetSending = true
        defer { targetSending = false }
        var sent: Double?
        do {
            while let t = desiredTarget, t != sent {
                if sent != nil { try await pause(0.3) }
                try await send(v2: [("airState.tempState.target", t, "Set")],
                               official: ["temperature": ["targetTemperature": t, "unit": "C"]])
                sent = t
            }
        } catch {
            // Nothing reached the AC: show its real temperature again instead of the value we hoped for.
            if let previous = sent ?? targetBeforeEdits {
                applyLocally { $0.targetTemp = previous }
            }
            desiredTarget = nil
            targetBeforeEdits = nil
            store.recentTarget = nil
            throw error
        }
        desiredTarget = nil
        targetBeforeEdits = nil
    }

    @discardableResult
    func setFan(_ fan: FanSpeed) async throws -> ACState {
        if restoring {
            queuedFan = fan
            return applyLocally { $0.fanRaw = fan.rawValue }
        }
        let s = try await knownState()
        if s.jet || store.jetSession != nil {
            // Leave Jet first (back to the pre-Jet temperature), then apply the chosen speed.
            var session = store.jetSession ?? JetSession(startedAt: .now, endsAt: .now, previousModeRaw: ACMode.cool.rawValue,
                                                         previousTarget: 24, previousFanRaw: fan.rawValue)
            session.previousFanRaw = fan.rawValue
            return try await restore(session, current: s)
        }
        return try await optimistic({ $0.fanRaw = fan.rawValue }) {
            try await send(v2: [("airState.windStrength", Double(fan.rawValue), "Set")],
                           official: ["airFlow": ["windStrength": fan.officialName]])
        }
    }

    // MARK: - Jet

    /// Jet (strongest fan, AC holds 18 °C) for `minutes`, then the previous mode, temperature and fan come back.
    @discardableResult
    func startJet(minutes: Int = AppConfig.defaultJetMinutes) async throws -> ACState {
        let s = try await knownState(maxAge: 60)
        guard s.online else { throw ThinQError.api(code: "0106", message: "") }
        let existing = store.jetSession
        let session = JetSession(
            startedAt: existing?.startedAt ?? .now,
            endsAt: Date().addingTimeInterval(TimeInterval(minutes * 60)),
            previousModeRaw: existing?.previousModeRaw ?? (s.jet ? ACMode.cool.rawValue : s.modeRaw),
            previousTarget: existing?.previousTarget ?? (s.jet ? 24 : s.targetTemp),
            previousFanRaw: existing?.previousFanRaw ?? s.fanRaw,
            armedAt: .now)

        desiredTarget = nil
        store.recentTarget = nil
        store.jetSession = session
        do {
            return try await optimistic({
                $0.isOn = true; $0.modeRaw = ACMode.cool.rawValue; $0.jet = true; $0.targetTemp = AppConfig.jetTemperature
            }) {
                if !s.isOn {
                    try await v2.control("airState.operation", 1, command: "Operation")
                    try await pause()
                }
                if s.modeRaw != ACMode.cool.rawValue {
                    try await v2.control("airState.opMode", Double(ACMode.cool.rawValue))
                    try await pause()
                }
                if !s.jet { try await v2.control("airState.wMode.jet", 1) }
            }
        } catch {
            store.jetSession = existing
            throw error
        }
    }

    /// Ends Jet now and puts back the previous settings.
    @discardableResult
    func stopJet() async throws -> ACState {
        let s = try await knownState(maxAge: 60)
        let session = store.jetSession ?? JetSession(startedAt: .now, endsAt: .now, previousModeRaw: ACMode.cool.rawValue,
                                                     previousTarget: 24, previousFanRaw: FanSpeed.five.rawValue)
        return try await restore(session, current: s)
    }

    /// Restores after a timed Jet run once it is due. Safe to call often (app timer, widget timeline).
    /// If you changed the temperature yourself during Jet, your setting is left alone.
    @discardableResult
    func checkJetSession() async -> Bool {
        guard !restoring, let session = store.jetSession, Date() >= session.endsAt else { return false }
        if Date().timeIntervalSince(session.endsAt) > 6 * 3600 { store.jetSession = nil; return false }
        guard let s = try? await refresh() else { return false }   // retry on the next check
        guard s.isOn, s.jet || s.targetTemp == AppConfig.jetTemperature else {
            store.jetSession = nil
            return false
        }
        return (try? await restore(session, current: s)) != nil
    }

    /// The AC's firmware switches Jet off by itself after about 30 minutes (seen live: on at ~00:34, off at ~01:07).
    /// While your chosen Jet time is still running, this puts it back on. Call it right after a fresh read.
    /// - Jet off 25+ minutes after it was last switched on, still Cool at 18 °C → the firmware limit: switch Jet back on.
    /// - Jet off sooner, still 18 °C → cancelled on the remote: end the run and put your settings back.
    /// - Temperature or mode changed → you took over: end the run and leave your setting alone.
    /// Returns true if it changed anything.
    @discardableResult
    func maintainJetSession() async -> Bool {
        guard !restoring, var session = store.jetSession, Date() < session.endsAt,
              let s = store.lastState, s.online, s.isOn, !s.jet else { return false }
        guard s.modeRaw == ACMode.cool.rawValue, s.targetTemp == AppConfig.jetTemperature else {
            store.jetSession = nil
            return true
        }
        let armed = session.armedAt ?? session.startedAt
        if Date().timeIntervalSince(armed) >= Self.firmwareJetLimitGuess {
            do {
                try await v2.control("airState.wMode.jet", 1)
            } catch {
                return false   // try again on the next check
            }
            session.armedAt = .now
            store.jetSession = session
            applyLocally { $0.jet = true }
            return true
        }
        return (try? await restore(session, current: s)) != nil
    }

    /// Jet turning off this long after it was switched on is treated as the AC's own timer, not you.
    static let firmwareJetLimitGuess: TimeInterval = 25 * 60

    /// Ends Jet with the newest picked temperature (or the pre-Jet one), then puts the previous mode and fan back.
    /// `current` is the state before any optimistic change.
    private func restore(_ session: JetSession, current s: ACState) async throws -> ACState {
        store.jetSession = nil
        guard s.isOn else {
            if desiredTarget != nil { try await flushTarget() }
            return store.lastState ?? s
        }
        restoring = true
        defer { restoring = false }

        if desiredTarget == nil { desiredTarget = session.previousTarget }
        let t = desiredTarget ?? session.previousTarget
        let mode = ACMode(rawValue: session.previousModeRaw)
        let fan = queuedFan ?? FanSpeed(rawValue: session.previousFanRaw)
        applyLocally {
            $0.jet = false; $0.targetTemp = t
            if let mode { $0.modeRaw = mode.rawValue }
            if let fan { $0.fanRaw = fan.rawValue }
        }

        if s.jet && t == AppConfig.jetTemperature {
            try? await v2.control("airState.wMode.jet", 0)   // setting 18 again wouldn't end Jet
            try await pause()
        }
        try await flushTarget()                              // ends Jet
        if let mode, mode != .cool {
            try await pause()
            try await v2.control("airState.opMode", Double(mode.rawValue))
        }
        let fanToSend = queuedFan ?? fan
        queuedFan = nil
        if let fanToSend {
            try await pause()
            try await v2.control("airState.windStrength", Double(fanToSend.rawValue))
        }
        if let late = queuedFan {                            // picked while the fan command was on its way
            queuedFan = nil
            try await pause()
            try await v2.control("airState.windStrength", Double(late.rawValue))
        }
        restoring = false
        if desiredTarget != nil { try await flushTarget() }  // picked again while restoring
        return store.lastState ?? s
    }

    // MARK: - Presets

    /// Coldest normal setting: Cool, 16 °C, fan speed 5 (no Jet, so it doesn't time out).
    @discardableResult
    func maxCool() async throws -> ACState {
        let s = try await knownState(maxAge: 60)
        store.jetSession = nil
        desiredTarget = nil
        store.recentTarget = RecentTarget(value: AppConfig.minTemp, at: .now)
        return try await optimistic({
            $0.isOn = true; $0.modeRaw = 0; $0.jet = false; $0.targetTemp = AppConfig.minTemp; $0.fanRaw = FanSpeed.five.rawValue
        }) {
            if !s.isOn {
                try await v2.control("airState.operation", 1, command: "Operation")
                try await pause()
            }
            if s.modeRaw != ACMode.cool.rawValue {
                try await v2.control("airState.opMode", Double(ACMode.cool.rawValue))
                try await pause()
            }
            try await v2.control("airState.tempState.target", AppConfig.minTemp)   // also ends Jet if it was on
            try await pause()
            try await v2.control("airState.windStrength", Double(FanSpeed.five.rawValue))
        }
    }

    /// Air purification on/off (v2 only; the official API has no equivalent for this model).
    @discardableResult
    func setAirClean(_ on: Bool) async throws -> ACState {
        try await optimistic({ $0.airClean = on }) {
            try await send(v2: [("airState.wMode.airClean", on ? 1 : 0, "Set")], official: nil)
        }
    }

    // MARK: - Swing and timers (official API)

    @discardableResult
    func setSwing(upDown: Bool? = nil, leftRight: Bool? = nil) async throws -> ACState {
        var wind: [String: Any] = [:]
        if let upDown { wind["rotateUpDown"] = upDown }
        if let leftRight { wind["rotateLeftRight"] = leftRight }
        return try await optimistic({
            if let upDown { $0.swingUpDown = upDown }
            if let leftRight { $0.swingLeftRight = leftRight }
        }) {
            try await official.control(["windDirection": wind])
        }
    }

    /// nil cancels.
    @discardableResult
    func setSleepTimer(minutes: Int?) async throws -> ACState {
        let body: [String: Any] = minutes.map { ["relativeHourToStop": $0 / 60, "relativeMinuteToStop": $0 % 60] }
            ?? ["relativeStopTimer": "UNSET"]
        return try await optimistic({ $0.sleepTimerMinutes = minutes }) {
            try await official.control(["sleepTimer": body])
        }
    }

    @discardableResult
    func setOffTimer(minutes: Int?) async throws -> ACState {
        let body: [String: Any] = minutes.map { ["relativeHourToStop": $0 / 60, "relativeMinuteToStop": $0 % 60] }
            ?? ["relativeStopTimer": "UNSET"]
        return try await optimistic({ $0.offTimerMinutes = minutes }) {
            try await official.control(["timer": body])
        }
    }

    @discardableResult
    func setOnTimer(minutes: Int?) async throws -> ACState {
        let body: [String: Any] = minutes.map { ["relativeHourToStart": $0 / 60, "relativeMinuteToStart": $0 % 60] }
            ?? ["relativeStartTimer": "UNSET"]
        return try await optimistic({ $0.onTimerMinutes = minutes }) {
            try await official.control(["timer": body])
        }
    }

    // MARK: - Helpers

    /// Shows the change right away, then does the network work; puts the old state back if that fails.
    private func optimistic(_ change: (inout ACState) -> Void, _ work: () async throws -> Void) async throws -> ACState {
        let before = store.lastState
        let after = applyLocally(change)
        do {
            try await work()
        } catch {
            if store.lastState == after, let before {
                store.lastState = before
                reloadWidgets()
            }
            throw error
        }
        return store.lastState ?? after
    }

    /// v2 first; if that fails and an official-API equivalent exists, use it instead.
    private func send(v2 commands: [(String, Double, String)], official body: [String: Any]?) async throws {
        do {
            for (i, c) in commands.enumerated() {
                if i > 0 { try await pause() }
                try await v2.control(c.0, c.1, command: c.2)
            }
        } catch {
            guard let body else { throw error }
            do { try await official.control(body) } catch { throw error }
        }
    }

    @discardableResult
    private func applyLocally(_ change: (inout ACState) -> Void) -> ACState {
        var s = store.lastState ?? ACState()
        change(&s)
        s.updated = .now
        store.lastState = s
        reloadWidgets()
        return s
    }

    private func pause(_ seconds: Double = 1.2) async throws {
        try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    static func clampTemp(_ t: Double) -> Double {
        min(AppConfig.maxTemp, max(AppConfig.minTemp, (t * 2).rounded() / 2))
    }

    private func reloadWidgets() {
        WidgetCenter.shared.reloadAllTimelines()
    }
}
