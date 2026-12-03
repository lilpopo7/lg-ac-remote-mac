import SwiftUI

@main
struct ACRemoteApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model: AppModel

    init() {
        let model = AppModel()
        _model = State(initialValue: model)
        AppDelegate.model = model
        // `--preview-window [--dark]` shows the popover in an ordinary window (for screenshots while designing).
        let args = CommandLine.arguments
        if args.contains("--showcase") {
            DispatchQueue.main.async { ShowcaseWindow.show(model: model, dark: !args.contains("--light")) }
        }
        if args.contains("--preview-window") {
            DispatchQueue.main.async { PreviewWindow.show(model: model, dark: args.contains("--dark")) }
        }
    }

    var body: some Scene {
        MenuBarExtra {
            PopoverView()
                .environment(model)
        } label: {
            MenuBarLabel(state: model.state, jetActive: model.state?.jet == true)
        }
        .menuBarExtraStyle(.window)
    }
}

struct MenuBarLabel: View {
    let state: ACState?
    let jetActive: Bool

    var body: some View {
        if let s = state, s.isOn {
            HStack(spacing: 3) {
                Image(systemName: jetActive ? "wind" : "air.conditioner.horizontal.fill")
                Text(jetActive ? "Jet" : s.targetTemp.tempString)
            }
        } else {
            Image(systemName: "air.conditioner.horizontal")
        }
    }
}

/// Opening AC Remote again (Spotlight, Launchpad, Finder) while it's running shows the panel in a window,
/// for when the menu bar icon is hidden behind the notch or turned off in System Settings → Menu Bar.
final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor static var model: AppModel?

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        MainActor.assumeIsolated {
            if let model = Self.model { PreviewWindow.show(model: model, dark: false) }
        }
        return false
    }
}

@MainActor
enum PreviewWindow {
    static var window: NSWindow?

    static func show(model: AppModel, dark: Bool) {
        if let window {   // already made once: just bring it back
            window.makeKeyAndOrderFront(nil)
            NSApp.activate()
            return
        }
        if CommandLine.arguments.contains("--demo") {
            model.demo = true
            EnergyLog.shared.useDemoData()
            model.updateEnergy()
            var s = ACState.placeholder
            s.updated = .now
            model.state = s
        }
        let host = NSHostingView(rootView: PopoverView().environment(model))
        let window = NSWindow(contentRect: NSRect(x: 240, y: 160, width: 360, height: 640),
                              styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = "AC Remote"
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        if dark { window.appearance = NSAppearance(named: .darkAqua) }
        if CommandLine.arguments.contains("--light") { window.appearance = NSAppearance(named: .aqua) }
        window.contentView = host
        window.setContentSize(host.fittingSize)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        self.window = window
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { window.setContentSize(host.fittingSize) }
    }
}
