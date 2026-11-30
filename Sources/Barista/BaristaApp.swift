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
    }
}

/// Background-only agent: no Dock icon, no windows, just the menu bar item.
/// Owns the model so `barista://` links reach it.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            guard let command = URLCommand(url) else {
                NSLog("Barista: ignored link \(url.absoluteString)")
                continue
            }
            model.perform(command)
        }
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

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: model.iconSymbol)
            if let count = model.iconCount {
                Text("\(count)")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .monospacedDigit()
            }
        }
    }
}
