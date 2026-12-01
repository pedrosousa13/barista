import SwiftUI
import AppKit

/// Background-only agent: no Dock icon, no windows, just the menu bar item.
/// Owns the model so `barista://` links reach it.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()
    private var statusBar: StatusBarController?
    private var settings: SettingsWindowController?
    private var updater: Updater?
    private var settingsRequests: NSObjectProtocol?
    private var popoverRequests: NSObjectProtocol?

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
        NSApp.mainMenu = Self.keyEquivalentMenu()
        let statusBar = StatusBarController(model: model)
        let updater = Updater()
        self.updater = updater
        let settings = SettingsWindowController(model: model, updater: updater)
        self.statusBar = statusBar
        self.settings = settings
        settingsRequests = NotificationCenter.default.addObserver(forName: .baristaOpenSettings, object: nil, queue: .main) { _ in
            Task { @MainActor in
                statusBar.closePanel()
                settings.show()
            }
        }
        popoverRequests = NotificationCenter.default.addObserver(forName: .baristaOpenPopover, object: nil, queue: .main) { _ in
            Task { @MainActor in statusBar.openPanel() }
        }
        if let path = DemoMode.screenshotPath {
            Task { @MainActor in DemoMode.renderScreenshot(to: path) }
        }
    }

    /// Never shown (Barista has no menu bar of its own), but it carries the
    /// key equivalents: ⌘W closes the settings window, ⌘Q quits.
    private static func keyEquivalentMenu() -> NSMenu {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        appMenu.addItem(withTitle: "Quit Barista", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)
        return main
    }
}
