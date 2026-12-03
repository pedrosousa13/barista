import AppKit
import Combine
import SwiftUI

/// The menu bar item and its popover panel, in AppKit.
///
/// SwiftUI's MenuBarExtra window resizes from its bottom-left corner and
/// animates while it does, so a popover whose content grows or shrinks
/// (a session ending, "N more" expanding) slid away from the menu bar. Here
/// Barista owns the panel: every content size change sets the frame with the
/// top edge held under the status item.
@MainActor
final class StatusBarController: NSObject, NSWindowDelegate {
    private let model: AppModel
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let panel: PopoverPanel
    private let hosting: NSHostingView<AnyView>
    /// SwiftUI's size for the content right now.
    private var contentSize: CGSize { hosting.fittingSize }
    private var clickMonitor: Any?
    private var modelChanges: AnyCancellable?
    private var layoutChanges: NSObjectProtocol?
    /// An update is queued for the next run-loop turn.
    private var updatePending = false
    private var symbolImages: [String: NSImage] = [:]
    private var shownCount: Int?
    /// When the panel last closed, so the click that closed it does not reopen it.
    private var lastClose = Date.distantPast

    init(model: AppModel) {
        self.model = model
        hosting = NSHostingView(rootView: AnyView(PopoverView().environmentObject(model).fixedSize()))
        panel = PopoverPanel(content: hosting)
        super.init()
        panel.delegate = self

        // A fixed name, so macOS and menu bar managers (Bartender, Ice, Thaw)
        // remember where the person put the item across launches and updates.
        statusItem.autosaveName = "Barista"
        statusItem.behavior = []
        // macOS remembers a hidden item per name (a menu bar manager or a
        // ⌘-drag can hide it) and would keep Barista out of sight for good.
        statusItem.isVisible = true

        if let button = statusItem.button {
            button.target = self
            button.action = #selector(togglePanel)
            button.imagePosition = .imageLeading
        }
        updateButton()
        // objectWillChange fires before the new value lands; read it a tick
        // later, once for all changes in this turn. A model change can change
        // the popover's height too; a closed panel is fitted when it opens.
        modelChanges = model.objectWillChange.sink { [weak self] _ in
            guard let self, !self.updatePending else { return }
            self.updatePending = true
            DispatchQueue.main.async {
                self.updatePending = false
                self.updateButton()
                if self.panel.isVisible { self.fitPanel() }
            }
        }
        // The popover's own layout changes ("N more", "Show fewer").
        layoutChanges = NotificationCenter.default.addObserver(forName: .baristaPopoverLayoutChanged, object: nil, queue: .main) { [weak self] _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.fitPanel() } }
        }
    }

    // MARK: - Menu bar item

    private func updateButton() {
        guard let button = statusItem.button else { return }
        // Set only what changed. Glyph and symbol images are cached, so an
        // unchanged icon is the same object.
        let image = model.iconImage ?? symbolImage(model.iconSymbol)
        if button.image !== image { button.image = image }
        let count = model.iconCount
        if count != shownCount {
            shownCount = count
            if let count {
                button.attributedTitle = NSAttributedString(string: " \(count)", attributes: [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold),
                    .baselineOffset: 0.5,
                ])
            } else {
                button.title = ""
            }
        }
        let headline = model.headline
        if button.toolTip != headline { button.toolTip = headline }
    }

    private func symbolImage(_ name: String) -> NSImage? {
        if let cached = symbolImages[name] { return cached }
        let symbol = NSImage(systemSymbolName: name, accessibilityDescription: "Barista")
        symbol?.isTemplate = true
        symbolImages[name] = symbol
        return symbol
    }

    // MARK: - Panel

    @objc private func togglePanel() {
        if panel.isVisible {
            closePanel()
        } else if Date().timeIntervalSince(lastClose) > 0.3 {
            // A click on the status item takes key from the open panel, which
            // closes it, before the button's action runs. That click meant
            // "close", so it must not reopen the panel.
            openPanel()
        }
    }

    func openPanel() {
        model.popoverVisible = true
        fitPanel()
        SettingsWindowController.activateApp()
        panel.makeKeyAndOrderFront(nil)
        // Becoming key focuses the first control (the screen-on checkbox) and
        // draws its focus ring. Start with nothing focused; Tab still reaches it.
        panel.makeFirstResponder(nil)
        statusItem.button?.highlight(true)
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in self?.closePanel() }
        }
    }

    func closePanel() {
        guard panel.isVisible else { return }
        lastClose = Date()
        panel.orderOut(nil)
        model.popoverVisible = false
        statusItem.button?.highlight(false)
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
    }

    func windowDidResignKey(_ notification: Notification) {
        closePanel()
    }

    /// Size the panel to its content and hang it from the status item:
    /// centred under the item, kept on screen, top edge fixed.
    private func fitPanel() {
        let size = contentSize
        guard size.width > 0, size.height > 0 else { return }
        // The item's place in the menu bar. A menu bar manager (Bartender,
        // Ice, Thaw) can hide it; a hidden item's window is not visible, and
        // then the popover hangs from the top-right of the main screen.
        var anchor: NSRect?
        if let button = statusItem.button, let buttonWindow = button.window,
           buttonWindow.occlusionState.contains(.visible) {
            let rect = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
            if NSScreen.screens.contains(where: { $0.frame.contains(NSPoint(x: rect.midX, y: rect.midY)) }) {
                anchor = rect
            }
        }
        let screen = anchor.flatMap { rect in
            NSScreen.screens.first { $0.frame.contains(NSPoint(x: rect.midX, y: rect.midY)) }
        } ?? NSScreen.main
        guard let screen else { return }
        let visible = screen.visibleFrame
        let top = min((anchor?.minY ?? visible.maxY) - 4, visible.maxY)
        var x = (anchor?.midX ?? visible.maxX) - size.width / 2
        x = min(max(x, visible.minX + 6), visible.maxX - size.width - 6)
        let height = min(size.height, top - visible.minY - 6)
        let frame = NSRect(x: x, y: top - height, width: size.width, height: height)
        guard frame != panel.frame else { return }
        panel.setFrame(frame, display: true)
        panel.contentView?.subviews.first?.frame = panel.contentView?.bounds ?? .zero
        panel.invalidateShadow()   // the shadow follows the rounded mask
    }
}

/// A borderless, rounded panel that can take keyboard focus, like a menu
/// bar app's popover without the arrow.
final class PopoverPanel: NSPanel {
    init(content: NSView) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isFloatingPanel = true
        level = .statusBar
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        isReleasedWhenClosed = false

        // Rounded with a mask image, not a layer corner radius: a layer mask
        // leaves bright fringe pixels on the corners against dark backgrounds.
        let background = NSVisualEffectView()
        background.material = .popover
        background.state = .active
        background.blendingMode = .behindWindow
        background.maskImage = Self.roundedMask(radius: 12)
        // Autoresizing, not constraints: with constraints AppKit would resize
        // the window to the content itself, from its bottom-left corner,
        // before StatusBarController could hold the top. Only fitPanel sizes it.
        content.translatesAutoresizingMaskIntoConstraints = true
        content.autoresizingMask = [.width, .height]
        background.addSubview(content)
        self.contentView = background
    }

    private static func roundedMask(radius: CGFloat) -> NSImage {
        let edge = radius * 2 + 1
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.set()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Escape closes the popover, as it does a menu.
    override func cancelOperation(_ sender: Any?) {
        (delegate as? StatusBarController)?.closePanel()
    }
}

/// The settings window, in AppKit so it opens from the popover and from
/// `barista://settings` alike.
@MainActor
final class SettingsWindowController {
    private var window: NSWindow?
    private let model: AppModel
    private let updater: Updater

    init(model: AppModel, updater: Updater) {
        self.model = model
        self.updater = updater
    }

    func show() {
        let screen = window?.screen ?? NSScreen.main
        let root = settingsView(height: fittingHeight(on: screen))
        let hosting: NSHostingController<AnyView>
        if let existing = window?.contentViewController as? NSHostingController<AnyView> {
            hosting = existing
            hosting.rootView = root
        } else {
            hosting = NSHostingController(rootView: root)
            hosting.sizingOptions = [.preferredContentSize]
            let window = SettingsWindow(contentViewController: hosting)
            window.title = "Barista Settings"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            self.window = window
        }
        guard let window else { return }
        // Size it now, not when SwiftUI next lays out, so it is placed by its
        // real size: fully on screen.
        let fitted = hosting.sizeThatFits(in: CGSize(width: 460, height: CGFloat.greatestFiniteMagnitude))
        window.setContentSize(NSSize(width: 460, height: fitted.height))
        if !window.isVisible { window.center() }
        if let visible = (window.screen ?? screen)?.visibleFrame, !visible.contains(window.frame) {
            var origin = window.frame.origin
            origin.y = min(max(origin.y, visible.minY), visible.maxY - window.frame.height)
            origin.x = min(max(origin.x, visible.minX), visible.maxX - window.frame.width)
            window.setFrameOrigin(origin)
        }
        Self.activateApp()
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }

    private func settingsView(height: CGFloat?) -> AnyView {
        AnyView(SettingsView(height: height).environmentObject(model).environmentObject(updater))
    }

    /// Nil when the whole form fits on the screen, else the tallest content
    /// height that does: the visible frame less the title bar and a margin.
    private func fittingHeight(on screen: NSScreen?) -> CGFloat? {
        guard let screen else { return nil }
        let titleBar = NSWindow.frameRect(forContentRect: .zero, styleMask: [.titled, .closable]).height
        let available = screen.visibleFrame.height - titleBar - 40
        let full = NSHostingController(rootView: settingsView(height: nil))
            .sizeThatFits(in: CGSize(width: 460, height: CGFloat.greatestFiniteMagnitude)).height
        return full > available ? available : nil
    }

    /// On macOS 14 and later the old call is only a request; the new one is
    /// honoured after a click in Barista (the gear button, the menu bar item).
    static func activateApp() {
        if #available(macOS 14, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
    }
}

/// The settings window closes with ⌘W even though Barista has no visible
/// menu bar to carry the shortcut.
final class SettingsWindow: NSWindow {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           event.charactersIgnoringModifiers == "w" {
            performClose(nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}
