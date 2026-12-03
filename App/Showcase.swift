import SwiftUI
import AppKit

// A scripted demo of the panel for screen recordings: `AC Remote --showcase [--light]`.
// Uses sample data and never talks to LG. A pointer clicks through the main features.

extension Notification.Name {
    /// Object: target temperature (Double). userInfo["duration"]: seconds.
    static let showcaseDial = Notification.Name("ACShowcaseDial")
}

struct ShowcaseTargetsKey: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

extension View {
    /// Reports this control's frame so the showcase pointer can find it (no effect outside the showcase).
    func showcaseTarget(_ id: String) -> some View {
        background(GeometryReader { g in
            Color.clear.preference(key: ShowcaseTargetsKey.self, value: [id: g.frame(in: .named("showcase"))])
        })
    }
}

@MainActor
@Observable
final class ShowcaseDirector {
    var pointer = CGPoint(x: 470, y: 820)
    var pressed = false
    var pointerVisible = false
    var caption = "Swipe the dial. Every half degree clicks 🔊"
    @ObservationIgnored var targets: [String: CGRect] = [:]
    @ObservationIgnored private let model: AppModel
    @ObservationIgnored private var started = false

    init(model: AppModel) { self.model = model }

    func start() {
        guard !started else { return }
        started = true
        Task { await run() }
    }

    private func run() async {
        // Open on motion: the pointer is already on the dial and the first swipe starts at once.
        if let dial = targets["dial"] {
            pointer = CGPoint(x: dial.midX - 65, y: dial.midY - 8)
        }
        pointerVisible = true

        // The dial: swipe colder, then warmer, then settle.
        await drag(dialTo: 19, duration: 1.3, approach: 0.05)
        await wait(0.45)
        await drag(dialTo: 26.5, duration: 1.5)
        await wait(0.45)
        await drag(dialTo: 22, duration: 1.0)
        await wait(0.35)

        // Quick taps add up.
        say("Tap fast. Every tap counts.")
        await tap("plus") { self.model.stepTarget(1) }
        await wait(0.12)
        await click(); model.stepTarget(1)
        await wait(0.8)

        // Mode and fan.
        say("Mode and fan, instantly")
        await tap("mode.Dry") { self.model.setMode(.dry) }
        await wait(0.5)
        await tap("mode.Cool") { self.model.setMode(.cool) }
        await wait(0.35)
        await tap("fan.3") { self.model.setFan(.three) }
        await wait(0.45)
        await tap("fan.5") { self.model.setFan(.five) }
        await wait(0.35)

        // Air purification.
        say("Air purification, one click")
        await tap("purify") { self.model.setAirClean(true) }
        await wait(0.6)

        // Jet: strongest fan, then everything goes back.
        say("Jet: the max fan LG locks behind 18°C")
        await tap("jet.start") { self.model.startJet(minutes: 30) }
        await wait(2.6)
        say("…then it puts your settings back")
        await tap("jet.stop") { self.model.stopJet() }
        await wait(1.6)

        await move(to: CGPoint(x: pointer.x + 60, y: pointer.y + 90), duration: 0.7)
        withAnimation(.easeIn(duration: 0.4)) { pointerVisible = false }
    }

    // MARK: Pointer moves

    private func center(_ id: String) -> CGPoint? {
        guard let r = targets[id] else { return nil }
        return CGPoint(x: r.midX, y: r.midY)
    }

    private func move(to p: CGPoint, duration: Double = 0.5) async {
        withAnimation(.timingCurve(0.45, 0, 0.2, 1, duration: duration)) { pointer = p }
        await wait(duration)
    }

    private func click() async {
        withAnimation(.easeOut(duration: 0.07)) { pressed = true }
        await wait(0.09)
        withAnimation(.easeOut(duration: 0.15)) { pressed = false }
    }

    private func tap(_ id: String, action: () -> Void) async {
        guard let p = center(id) else { return }
        await move(to: p, duration: 0.5)
        await click()
        action()
    }

    /// Click-drag on the dial: dragging right lowers the temperature, left raises it (13 pt per half degree).
    private func say(_ text: String) {
        withAnimation(.smooth(duration: 0.35)) { caption = text }
    }

    private func drag(dialTo t: Double, duration: Double, approach: Double = 0.45) async {
        guard let dial = targets["dial"] else { return }
        let bars = (t - model.displayTarget) / RulerEngine.step
        let distance = -bars * 13
        let startX = dial.midX - distance / 2
        await move(to: CGPoint(x: startX, y: dial.midY - 8), duration: approach)
        withAnimation(.easeOut(duration: 0.07)) { pressed = true }
        await wait(0.08)
        NotificationCenter.default.post(name: .showcaseDial, object: t, userInfo: ["duration": duration])
        withAnimation(.timingCurve(0.33, 1, 0.68, 1, duration: duration)) { pointer.x = startX + distance }
        await wait(duration)
        withAnimation(.easeOut(duration: 0.15)) { pressed = false }
    }

    private func wait(_ seconds: Double) async {
        try? await Task.sleep(for: .seconds(seconds))
    }
}

struct ShowcaseView: View {
    @Environment(AppModel.self) private var model
    @State var director: ShowcaseDirector
    let dark: Bool

    var body: some View {
        ZStack {
            backdrop
            VStack(spacing: 16) {
                VStack(spacing: 5) {
                    Text("AC REMOTE  ·  for LG ThinQ air conditioners")
                        .font(.system(size: 11, weight: .semibold))
                        .tracking(1.2)
                        .opacity(0.6)
                    Text(director.caption)
                        .font(.system(size: 23, weight: .bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .id(director.caption)
                        .transition(.blurReplace)
                }
                .frame(height: 54)
                .foregroundStyle(dark ? Color.white : Color(white: 0.12))

                PopoverView()
                    .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(.white.opacity(dark ? 0.12 : 0.6), lineWidth: 1))
                    .shadow(color: .black.opacity(dark ? 0.5 : 0.18), radius: 30, y: 14)
            }
            pointer
        }
        .frame(width: 600, height: 790)
        .coordinateSpace(.named("showcase"))
        .onPreferenceChange(ShowcaseTargetsKey.self) { director.targets = $0 }
        .environment(\.colorScheme, dark ? .dark : .light)
    }

    private var backdrop: some View {
        MeshGradient(width: 3, height: 3,
                     points: [[0, 0], [0.5, 0], [1, 0], [0, 0.5], [0.55, 0.45], [1, 0.5], [0, 1], [0.5, 1], [1, 1]],
                     colors: dark
                        ? [Color(red: 0.05, green: 0.10, blue: 0.28), Color(red: 0.10, green: 0.06, blue: 0.24), Color(red: 0.02, green: 0.22, blue: 0.36),
                           Color(red: 0.06, green: 0.20, blue: 0.42), Color(red: 0.04, green: 0.05, blue: 0.12), Color(red: 0.20, green: 0.08, blue: 0.20),
                           Color(red: 0.02, green: 0.30, blue: 0.44), Color(red: 0.08, green: 0.12, blue: 0.30), Color(red: 0.35, green: 0.14, blue: 0.10)]
                        : [Color(red: 0.80, green: 0.88, blue: 1.00), Color(red: 0.93, green: 0.92, blue: 1.00), Color(red: 0.78, green: 0.93, blue: 1.00),
                           Color(red: 0.86, green: 0.92, blue: 1.00), Color(red: 0.98, green: 0.98, blue: 1.00), Color(red: 1.00, green: 0.91, blue: 0.86),
                           Color(red: 0.76, green: 0.90, blue: 1.00), Color(red: 0.93, green: 0.93, blue: 0.99), Color(red: 1.00, green: 0.84, blue: 0.74)])
    }

    private var pointer: some View {
        ZStack(alignment: .topLeading) {
            Circle()
                .fill(Color.white.opacity(director.pressed ? 0.35 : 0))
                .frame(width: 34, height: 34)
                .offset(x: -17, y: -17)
                .scaleEffect(director.pressed ? 1 : 0.4, anchor: .topLeading)
            Image(systemName: "cursorarrow")
                .font(.system(size: 22, weight: .regular))
                .foregroundStyle(.black)
                .shadow(color: .white, radius: 0, x: 1, y: 0)
                .shadow(color: .white, radius: 0, x: -1, y: 0)
                .shadow(color: .white, radius: 0, x: 0, y: 1)
                .shadow(color: .white, radius: 0, x: 0, y: -1)
                .shadow(color: .black.opacity(0.35), radius: 3, y: 2)
                .scaleEffect(director.pressed ? 0.86 : 1, anchor: .topLeading)
                .offset(x: -5, y: -3)
        }
        .position(x: director.pointer.x + 12, y: director.pointer.y + 14)
        .opacity(director.pointerVisible ? 1 : 0)
        .allowsHitTesting(false)
    }
}

/// Borderless window (square corners, so the recording has no transparent edges).
final class ShowcaseWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    private static var current: ShowcaseWindow?

    @MainActor
    static func show(model: AppModel, dark: Bool) {
        model.demo = true
        EnergyLog.shared.useDemoData()
        model.updateEnergy()
        var s = ACState.placeholder
        s.updated = .now
        model.state = s

        let director = ShowcaseDirector(model: model)
        let root = ShowcaseView(director: director, dark: dark).environment(model)
        let host = NSHostingView(rootView: root)
        let window = ShowcaseWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 790),
                                    styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        window.isReleasedWhenClosed = false
        window.hasShadow = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        if let screen = NSScreen.main {
            let f = screen.visibleFrame
            window.setFrameOrigin(NSPoint(x: f.midX - 300, y: f.maxY - 790 - 4))
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        current = window

        // Start when the recorder says it's rolling (or after a few seconds if it never does).
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("ACRemoteShowcaseGo"), object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { director.start() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { director.start() }
    }
}
