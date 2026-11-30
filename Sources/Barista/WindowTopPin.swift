import SwiftUI
import AppKit

/// Keeps the popover hanging from the menu bar when its content changes
/// height. AppKit resizes a window around its bottom-left corner, so when the
/// popover's content gets shorter while it is open (the scan on open drops a
/// session that ended, or one ends mid-view), the window's top slides down and
/// leaves a gap under the menu bar. This moves the window back so its top edge
/// stays where the system placed it.
struct WindowTopPin: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { PinView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class PinView: NSView {
        private var top: CGFloat?
        private var observers: [NSObjectProtocol] = []

        deinit { observers.forEach(NotificationCenter.default.removeObserver) }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            guard let window else { return }
            top = min(window.frame.maxY, Self.menuBarBottom(of: window))
            let center = NotificationCenter.default
            // The system places the window under the menu bar each time it
            // opens, then makes it key: that placement is the top to hold.
            // Moves are not tracked, because when content grows macOS pushes
            // the window against the screen edge, and that is not a place to keep.
            observers.append(center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main) { [weak self] _ in
                guard let self, let window = self.window else { return }
                self.top = min(window.frame.maxY, Self.menuBarBottom(of: window))
            })
            observers.append(center.addObserver(forName: NSWindow.didResizeNotification, object: window, queue: .main) { [weak self] _ in
                self?.keepTop()
            })
        }

        private static func menuBarBottom(of window: NSWindow) -> CGFloat {
            window.screen?.visibleFrame.maxY ?? .greatestFiniteMagnitude
        }

        private func keepTop() {
            guard let window, window.isVisible else { return }
            let target = min(top ?? Self.menuBarBottom(of: window), Self.menuBarBottom(of: window))
            let frame = window.frame
            guard abs(frame.maxY - target) > 0.5 else { return }
            window.setFrameOrigin(NSPoint(x: frame.minX, y: target - frame.height))
        }
    }
}
