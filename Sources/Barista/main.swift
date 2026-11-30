import AppKit

// A plain AppKit app: the menu bar item, popover and settings window are all
// AppKit-owned (StatusBarController). SwiftUI's App lifecycle opened empty
// windows for its placeholder scenes, so it is not used.
MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
}
