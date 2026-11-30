import SwiftUI
import AppKit

@main
struct BaristaApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        let model = delegate.model
        MenuBarExtra {
            PopoverView()
                .environmentObject(model)
                // Here, not in PopoverView: the demo screenshot renders
                // PopoverView with ImageRenderer, which cannot draw AppKit views.
                .background(WindowTopPin())
        } label: {
            MenuBarLabel(model: model)
        }
        .menuBarExtraStyle(.window)

        Window("Barista Settings", id: SettingsView.windowID) {
            SettingsView()
                .environmentObject(model)
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)
    }
}

/// Background-only agent: no Dock icon, no windows, just the menu bar item.
/// Owns the model so `barista://` links reach it.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()

    /// SwiftUI's lifecycle does not pass URLs to `application(_:open:)` for
    /// an app with no window scene, so take the Apple Event directly.
    func applicationWillFinishLaunching(_ notification: Notification) {
        NSAppleEventManager.shared().setEventHandler(
            self, andSelector: #selector(handleURL(_:reply:)),
            forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
    }

    @objc private func handleURL(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        guard let string = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue,
              let url = URL(string: string) else { return }
        guard let command = URLCommand(url) else {
            NSLog("Barista: ignored link \(string)")
            return
        }
        model.perform(command)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        if let path = DemoMode.screenshotPath {
            Task { @MainActor in DemoMode.renderScreenshot(to: path) }
        }
    }
}

/// The menu bar glyph. Cup fills when a hold is active; the count is agents
/// mid-turn.
struct MenuBarLabel: View {
    @ObservedObject var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        HStack(spacing: 3) {
            if let image = model.iconImage {
                Image(nsImage: image)
            } else {
                Image(systemName: model.iconSymbol)
            }
            if let count = model.iconCount {
                Text("\(count)")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .monospacedDigit()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .baristaOpenSettings)) { _ in
            openWindow(id: SettingsView.windowID)
            NSApp.activate(ignoringOtherApps: true)
        }
    }
}
