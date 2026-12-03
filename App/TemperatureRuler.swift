import SwiftUI
import AppKit

/// A side-scrolling dial of temperature bars (16–30 °C in half degrees).
///
/// Move it with a two-finger swipe (horizontal or vertical) on the trackpad, a mouse wheel, by click-dragging,
/// by clicking a bar, or with the arrow keys. Every bar that passes the centre clicks (sound + trackpad haptic);
/// it always comes to rest exactly on a bar, and only then is the value sent to the AC.
struct TemperatureRuler: View {
    /// What the app currently shows (°C).
    let value: Double
    var enabled: Bool = true
    /// Live, as each bar passes the centre.
    var onPreview: (Double) -> Void = { _ in }
    /// When the dial comes to rest after you moved it.
    var onCommit: (Double) -> Void = { _ in }

    @State private var engine = RulerEngine()

    static func index(for temperature: Double) -> Double {
        ((ACService.clampTemp(temperature) - AppConfig.minTemp) / RulerEngine.step).rounded()
    }

    static func temperature(at index: Int) -> Double {
        AppConfig.minTemp + Double(index) * RulerEngine.step
    }

    var body: some View {
        let position = engine.position
        let spacing = engine.spacing
        let count = engine.count
        Canvas { context, size in
            RulerEngine.draw(context, size: size, position: position, spacing: spacing, count: count)
        }
        .mask(
            LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.18),
                                   .init(color: .black, location: 0.82), .init(color: .clear, location: 1)],
                           startPoint: .leading, endPoint: .trailing)
        )
        .overlay(alignment: .top) {
            // The glass "lens" with the selected bar shown on top of it.
            let selected = Self.temperature(at: Int(min(Double(count - 1), max(0, position)).rounded()))
            ZStack {
                Color.clear
                    .frame(width: 22, height: 56)
                    .glassEffect(.clear, in: Capsule())
                Capsule()
                    .fill(TemperaturePalette.color(for: selected))
                    .frame(width: 4, height: 38)
                    .shadow(color: TemperaturePalette.color(for: selected).opacity(0.6), radius: 4)
            }
            .allowsHitTesting(false)
        }
        .frame(height: 72)
        .contentShape(Rectangle())
        .opacity(enabled ? 1 : 0.4)
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { engine.dragChanged($0) }
                .onEnded { engine.dragEnded($0) }
        )
        .onHover { engine.hovering = $0 }
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }, action: { engine.width = $0 })
        .focusable(enabled)
        .focusEffectDisabled()
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
            engine.nudge(press.key == .leftArrow || press.key == .downArrow ? -1 : 1)
            return .handled
        }
        .accessibilityElement()
        .accessibilityLabel("Temperature")
        .accessibilityValue(value.tempString)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: engine.nudge(1)
            case .decrement: engine.nudge(-1)
            @unknown default: break
            }
        }
        .onAppear {
            engine.onPreview = { onPreview(Self.temperature(at: $0)) }
            engine.onCommit = { onCommit(Self.temperature(at: $0)) }
            engine.enabled = enabled
            engine.jump(to: Self.index(for: value))
            engine.installScrollMonitor()
        }
        .onDisappear { engine.teardown() }
        .onReceive(NotificationCenter.default.publisher(for: .showcaseDial)) { note in
            guard let t = note.object as? Double else { return }
            engine.sweep(to: Self.index(for: t), duration: note.userInfo?["duration"] as? Double ?? 1.2)
        }
        .showcaseTarget("dial")
        .onChange(of: value) { _, new in engine.follow(Self.index(for: new)) }
        .onChange(of: enabled) { _, new in engine.enabled = new }
    }
}

/// Position, physics and input handling for `TemperatureRuler`. Position is in bar units (0 = 16 °C).
@MainActor
@Observable
final class RulerEngine {
    nonisolated static let step = 0.5

    private(set) var position: Double = 0

    @ObservationIgnored let spacing: CGFloat = 13
    @ObservationIgnored let count = Int(((AppConfig.maxTemp - AppConfig.minTemp) / RulerEngine.step).rounded()) + 1
    @ObservationIgnored var width: CGFloat = 320
    @ObservationIgnored var hovering = false
    @ObservationIgnored var enabled = true
    @ObservationIgnored var onPreview: (Int) -> Void = { _ in }
    @ObservationIgnored var onCommit: (Int) -> Void = { _ in }

    @ObservationIgnored private var lastIndex = 0
    @ObservationIgnored private var pastEdge = false
    @ObservationIgnored private var interacting = false
    @ObservationIgnored private var dragStart: Double?
    @ObservationIgnored private var dragging = false
    @ObservationIgnored private var animator: Task<Void, Never>?
    @ObservationIgnored private var animationTarget: Double?
    @ObservationIgnored private var settleTask: Task<Void, Never>?
    @ObservationIgnored private var monitor: Any?

    private var maxIndex: Double { Double(count - 1) }
    private func clamp(_ p: Double) -> Double { min(maxIndex, max(0, p)) }

    // MARK: Moving

    private func move(to p: Double, user: Bool) {
        position = p
        let i = Int(clamp(p).rounded())
        if i != lastIndex {
            lastIndex = i
            if user {
                TickFeedback.shared.tick(major: i % 2 == 0)
                onPreview(i)
            }
        }
        let beyond = p < -0.15 || p > maxIndex + 0.15
        if user, beyond, !pastEdge { TickFeedback.shared.edge() }
        pastEdge = beyond
    }

    /// Glides to `target` (a bar), clicking past every bar on the way. User moves commit when they land.
    private func animate(to target: Double, user: Bool) {
        animator?.cancel()
        animationTarget = target
        if user { interacting = true }
        animator = Task { [weak self] in
            guard let self else { return }
            var last = CACurrentMediaTime()
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(6))
                if Task.isCancelled { return }
                let now = CACurrentMediaTime()
                let dt = min(0.05, now - last)
                last = now
                let diff = target - self.position
                if abs(diff) < 0.003 { break }
                self.move(to: self.position + diff * (1 - exp(-dt / 0.06)), user: user)
            }
            if Task.isCancelled { return }
            self.move(to: target, user: user)
            self.animator = nil
            self.animationTarget = nil
            if user {
                self.interacting = false
                self.onCommit(Int(target.rounded()))
            }
        }
    }

    private func stopMotion() {
        animator?.cancel()
        animator = nil
        animationTarget = nil
        settleTask?.cancel()
    }

    /// Without animation or sound (first appearance).
    func jump(to index: Double) {
        stopMotion()
        interacting = false
        position = index
        lastIndex = Int(index)
    }

    /// The value changed somewhere else (refresh, widget, +/- buttons): glide there silently.
    func follow(_ index: Double) {
        guard !interacting, dragStart == nil, abs(index - position) > 0.001 else { return }
        animate(to: index, user: false)
    }

    /// Showcase recording: a scripted swipe to `target`, with an ease-out like a real flick (clicks included).
    func sweep(to target: Double, duration: Double) {
        stopMotion()
        interacting = true
        let start = position
        let goal = clamp(target)
        animator = Task { [weak self] in
            guard let self else { return }
            let t0 = CACurrentMediaTime()
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(6))
                if Task.isCancelled { return }
                let p = min(1, (CACurrentMediaTime() - t0) / duration)
                self.move(to: start + (goal - start) * (1 - pow(1 - p, 3)), user: true)
                if p >= 1 { break }
            }
            self.animator = nil
            self.interacting = false
            self.onCommit(Int(goal.rounded()))
        }
    }

    /// One bar per arrow key / accessibility step.
    func nudge(_ bars: Int) {
        guard enabled else { return }
        let base = animationTarget ?? position.rounded()
        let target = clamp(base + Double(bars))
        if target == base { TickFeedback.shared.edge(); return }
        settleTask?.cancel()
        animate(to: target, user: true)
    }

    // MARK: Click and drag

    func dragChanged(_ g: DragGesture.Value) {
        guard enabled else { return }
        if dragStart == nil {
            stopMotion()
            dragStart = position
            dragging = false
            interacting = true
        }
        if !dragging, abs(g.translation.width) < 3 { return }
        dragging = true
        let raw = (dragStart ?? position) - Double(g.translation.width / spacing)
        move(to: rubberBand(raw), user: true)
    }

    func dragEnded(_ g: DragGesture.Value) {
        defer { dragStart = nil; dragging = false }
        guard enabled else { interacting = false; return }
        if !dragging {
            // A click: go to the bar under the pointer.
            let target = position + Double((g.location.x - width / 2) / spacing)
            animate(to: clamp(target.rounded()), user: true)
            return
        }
        let velocity = -Double(g.velocity.width / spacing)   // bars per second
        animate(to: clamp((position + velocity * 0.16).rounded()), user: true)
    }

    private func rubberBand(_ p: Double) -> Double {
        if p < 0 { return -min(1.2, -p * 0.3) }
        if p > maxIndex { return maxIndex + min(1.2, (p - maxIndex) * 0.3) }
        return p
    }

    // MARK: Trackpad and mouse wheel

    func installScrollMonitor() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self else { return event }
            let handled = MainActor.assumeIsolated { self.scroll(event) }
            return handled ? nil : event
        }
    }

    func teardown() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        stopMotion()
        interacting = false
        dragStart = nil
        hovering = false
    }

    private func scroll(_ e: NSEvent) -> Bool {
        guard enabled, hovering, dragStart == nil else { return false }
        if e.hasPreciseScrollingDeltas {
            // Trackpad / Magic Mouse: the bars follow your fingers, including macOS's own momentum.
            let dx = e.scrollingDeltaX, dy = e.scrollingDeltaY
            let d = abs(dx) >= abs(dy) ? dx : dy
            animator?.cancel()
            animator = nil
            animationTarget = nil
            interacting = true
            if d != 0 {
                var bars = -Double(d / spacing)
                if (position <= 0 && bars < 0) || (position >= maxIndex && bars > 0) { bars *= 0.3 }
                move(to: min(maxIndex + 1.2, max(-1.2, position + bars)), user: true)
            }
            let finished = e.momentumPhase == .ended || e.phase == .cancelled
            scheduleSettle(after: finished ? 0 : 0.1)
        } else {
            // Mouse wheel: one bar per notch.
            var d = e.scrollingDeltaY != 0 ? e.scrollingDeltaY : -e.scrollingDeltaX
            if e.isDirectionInvertedFromDevice { d = -d }
            guard d != 0 else { return true }
            nudge(d > 0 ? 1 : -1)
        }
        return true
    }

    private func scheduleSettle(after delay: Double) {
        settleTask?.cancel()
        settleTask = Task { [weak self] in
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            guard !Task.isCancelled, let self, self.dragStart == nil else { return }
            self.animate(to: self.clamp(self.position.rounded()), user: true)
        }
    }

    // MARK: Drawing

    nonisolated static func draw(_ context: GraphicsContext, size: CGSize, position: Double, spacing: CGFloat, count: Int) {
        let mid = size.width / 2
        let baseline: CGFloat = 52
        let reach = Double(mid / spacing) + 1
        let first = max(0, Int((position - reach).rounded(.down)))
        let last = min(count - 1, Int((position + reach).rounded(.up)))
        guard first <= last else { return }
        for i in first...last {
            let d = Double(i) - position
            let x = mid + CGFloat(d) * spacing
            let whole = i % 2 == 0
            let near = max(0, 1 - abs(d) / 3.2)
            let lift = near * near * (3 - 2 * near)             // smoothstep: bars swell near the centre
            let height = (whole ? 20 : 12) + CGFloat(lift) * 28
            let barWidth: CGFloat = whole ? 3 : 2
            let temperature = AppConfig.minTemp + Double(i) * step
            let alpha = (whole ? 0.55 : 0.32) + 0.45 * lift
            let rect = CGRect(x: x - barWidth / 2, y: baseline - height, width: barWidth, height: height)
            context.fill(Path(roundedRect: rect, cornerRadius: barWidth / 2),
                         with: .color(TemperaturePalette.color(for: temperature).opacity(alpha)))
            if i % 4 == 0 {
                let label = context.resolve(
                    Text("\(Int(temperature))")
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .foregroundStyle(Color.secondary.opacity(0.5 + 0.5 * lift))
                )
                context.draw(label, at: CGPoint(x: x, y: baseline + 12))
            }
        }
    }
}
