import SwiftUI
import AppKit
import ServiceManagement
import BaristaCore

/// The popover shown when the menu bar cup is clicked. Header verdict, the
/// rules and the sessions they cover, then the "right now" intent chips.
struct PopoverView: View {
    @EnvironmentObject private var model: AppModel
    // Collapsed sections, remembered between opens.
    @AppStorage("popover.settingsOpen") private var settingsOpen = false
    @AppStorage("popover.idleAgentsOpen") private var idleAgentsOpen = false
    @AppStorage("popover.otherHoldsOpen") private var otherHoldsOpen = false
    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled

    private let accent = Color(red: 0.706, green: 0.388, blue: 0.184) // #B4632F

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header

            if model.restNow {
                restBanner
            } else {
                rulesAndSessions
            }

            if !model.otherHolds.isEmpty {
                Divider()
                otherHoldsSection
            }

            Divider()
            footer
        }
        .frame(width: 320)
        // Fresh state on open, even between the slower idle scans. A
        // .window MenuBarExtra can keep this view alive between opens, so
        // onAppear alone may fire only once; its window becoming key fires on
        // every open. Barista has no other window. tick() skips a scan already
        // in flight, so both firing is harmless.
        .onAppear { model.tick() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            model.tick()
        }
    }

    // MARK: - Sections

    private var header: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Circle()
                    .fill(model.decision.systemHold ? accent : Color.secondary.opacity(0.4))
                    .frame(width: 9, height: 9)
                Text("Barista")
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                Spacer()
                Text(model.decision.systemHold ? "awake" : "sleeps")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Text(model.headline)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let line = model.ledgerLine {
                Text(line)
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 10)
    }

    private var restBanner: some View {
        HStack {
            Text("Paused. Barista isn't keeping the Mac awake.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Spacer()
            Button("Resume") { model.resume() }
                .buttonStyle(.borderedProminent)
                .tint(accent)
        }
        .padding(14)
    }

    /// Cap visible sessions per rule so 20 or 30 agents stay usable. Sessions
    /// are already sorted working-first, so the shown ones are the ones you act
    /// on; the rest collapse into a "+ N more" row. Rendered as a plain stack:
    /// a ScrollView here collapses to zero height inside a menu bar popover,
    /// and the per-rule cap already bounds the height.
    private let maxSessionsShown = 5

    /// Agent rules are standing workflows and always show. Batch rules
    /// (ffmpeg and friends) are transient: their row appears only while the
    /// process actually exists, so the default list never carries dead rows
    /// for tools you are not running.
    private var visibleRules: [Rule] {
        model.rules.filter { rule in
            switch rule.kind {
            case .whileAgentWorking:
                return model.installedAgentRuleIDs.contains(rule.id)
                    || model.sessions.contains { $0.ruleID == rule.id }
            case .whileProcessRuns: return model.runningBatchRuleIDs.contains(rule.id)
            }
        }
    }

    /// Agents with no session right now fold into one row, so the list shows
    /// what is running and not every tool you have installed.
    private var idleAgentRules: [Rule] {
        visibleRules.filter { rule in
            rule.kind == .whileAgentWorking && !model.sessions.contains { $0.ruleID == rule.id }
        }
    }

    private var rulesAndSessions: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(visibleRules.filter { !idleAgentRules.contains($0) }) { rule in
                ruleRow(rule)
                let ruleSessions = model.sessions.filter { $0.ruleID == rule.id }
                ForEach(ruleSessions.prefix(maxSessionsShown)) { session in
                    sessionRow(session)
                }
                if ruleSessions.count > maxSessionsShown {
                    moreRow(hidden: ruleSessions.count - maxSessionsShown,
                            hiddenWorking: ruleSessions.dropFirst(maxSessionsShown).filter(\.isWorking).count)
                }
            }
            let idle = idleAgentRules
            if !idle.isEmpty {
                CollapsibleHeader(title: idle.count == visibleRules.count ? "\(idle.count) agents" : "\(idle.count) more agent\(idle.count == 1 ? "" : "s")",
                                  detail: "no sessions running", isOpen: $idleAgentsOpen)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 5)
                if idleAgentsOpen {
                    ForEach(idle) { rule in ruleRow(rule) }
                }
            }
        }
        .padding(.vertical, 4)
    }

    /// Holds Barista does not own, so "why is my Mac still awake" has an
    /// answer even when Barista is paused.
    private var otherHoldsSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            CollapsibleHeader(title: "Also keeping the Mac awake",
                              detail: Self.holdNames(model.otherHolds), isOpen: $otherHoldsOpen)
            if otherHoldsOpen {
                ForEach(model.otherHolds.prefix(4)) { hold in
                    HStack(spacing: 4) {
                        Text(hold.process)
                            .font(.system(size: 11.5, weight: .medium))
                        Text([hold.onBehalfOf.map { "for \($0)" }, hold.name, hold.keepsDisplayOn ? "screen on" : nil]
                            .compactMap { $0 }.joined(separator: " · "))
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Spacer(minLength: 0)
                    }
                    .help("pid \(hold.pid): \(hold.name)")
                }
                if model.otherHolds.count > 4 {
                    Text("+ \(model.otherHolds.count - 4) more")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private func moreRow(hidden: Int, hiddenWorking: Int) -> some View {
        HStack {
            Text(hiddenWorking > 0
                 ? "+ \(hidden) more (\(hiddenWorking) working)"
                 : "+ \(hidden) more")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.leading, 34)
        .padding(.trailing, 14)
        .padding(.vertical, 3)
    }

    private func ruleRow(_ rule: Rule) -> some View {
        HStack(spacing: 8) {
            if DemoMode.isScreenshotRun {
                DemoSwitch(on: rule.enabled, tint: accent)
            } else {
                Toggle("", isOn: Binding(
                    get: { rule.enabled },
                    set: { model.setRule(id: rule.id, enabled: $0) }
                ))
                .toggleStyle(.switch)
                .labelsHidden()
                .tint(accent)
                .scaleEffect(0.8)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(rule.displayName)
                    .font(.system(size: 12.5, weight: .semibold))
                Text(ruleSubtitle(rule))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 5)
    }

    private func sessionRow(_ session: AgentSession) -> some View {
        HStack(spacing: 8) {
            Circle()
                .fill(session.isWorking ? accent : Color.secondary.opacity(0.4))
                .frame(width: 6, height: 6)
            VStack(alignment: .leading, spacing: 0) {
                Text(sessionName(session))
                    .font(.system(size: 11.5, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
                // Longest variant that fits on one line; the last one truncates.
                ViewThatFits(in: .horizontal) {
                    ForEach(sessionDetailVariants(session), id: \.self) { detail in
                        Text(detail).lineLimit(1)
                    }
                }
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.leading, 34)
        .padding(.trailing, 14)
        .padding(.vertical, 3)
        .opacity(session.isWorking ? 1 : 0.65)
        .contentShape(Rectangle())
        .onTapGesture { model.reveal(session) }
        .help(session.host.map { "Click to open \($0). \(session.shortFolder)" }
              ?? "Click to show \(session.shortFolder) in Finder")
    }

    /// Thread title when the agent or its app reports one, else the folder.
    private func sessionName(_ session: AgentSession) -> String {
        if let title = session.title, !title.isEmpty { return title }
        return session.folderLabel.isEmpty ? "pid \(session.pid)" : session.folderLabel
    }

    /// The detail line from fullest to shortest, for the popover to pick the
    /// first that fits: "working · xcodebuild running · T3 Code · personal ·
    /// checkout-service", then without the host app, then without the folder.
    /// State, running command and account always stay.
    func sessionDetailVariants(_ session: AgentSession) -> [String] {
        let state = session.isWorking ? "working" : "waiting for you"
        let folder = session.title?.isEmpty == false && !session.folderLabel.isEmpty ? session.folderLabel : nil
        func line(host: Bool, folder includeFolder: Bool) -> String {
            [state, session.activity, host ? session.host : nil, session.account,
             includeFolder ? folder : nil]
                .compactMap { $0 }
                .joined(separator: " · ")
        }
        var variants: [String] = []
        for candidate in [line(host: true, folder: true), line(host: false, folder: true),
                          line(host: false, folder: false)] where !variants.contains(candidate) {
            variants.append(candidate)
        }
        return variants
    }

    /// Manual holds, two axes. The chip row is the duration: quick presets
    /// plus a menu carrying the longer holds and "Until I turn it off". The
    /// checkbox beneath is the screen modifier. Every chip is a toggle: click
    /// to hold, click again to stop; active pins count down in place.
    private let quickPins = [30, 60, 120]
    private static let menuPins = [180, 240, 360, 480]

    private var footer: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Keep awake")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
            HStack(spacing: 6) {
                ForEach(quickPins, id: \.self) { minutes in
                    chip(pinChipTitle(minutes: minutes), active: isPinned(minutes: minutes)) {
                        isPinned(minutes: minutes) ? model.clearPin() : model.pin(minutes: minutes)
                    }
                    .help("Keep the Mac awake for \(Self.durationHelp(minutes)), whatever agents do")
                }
                moreChip
            }
            screenOnRow
            CollapsibleHeader(title: "Settings", detail: nil, isOpen: $settingsOpen)
                .padding(.top, 4)
            if settingsOpen && !DemoMode.isScreenshotRun {
                VStack(alignment: .leading, spacing: 3) {
                    notifyRow
                    openAtLoginRow
                    glyphRow
                }
                .padding(.leading, 14)
            }
            HStack {
                if DemoMode.isScreenshotRun {
                    // ImageRenderer cannot draw a Menu.
                    Text("Pause Barista")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                } else {
                Menu {
                    Button("For 30 minutes") { model.rest(minutes: 30) }
                    Button("For 1 hour") { model.rest(minutes: 60) }
                    Button("For 2 hours") { model.rest(minutes: 120) }
                    Divider()
                    Button("Until I resume") { model.rest() }
                } label: {
                    Text("Pause Barista")
                        .font(.system(size: 11))
                } primaryAction: {
                    model.rest(minutes: 60)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .foregroundStyle(.secondary)
                .help("Stop keeping the Mac awake for an hour; the arrow has other lengths. The Mac sleeps on its normal schedule, then Barista resumes.")
                }
                Spacer()
                Button("Quit Barista") { NSApplication.shared.terminate(nil) }
                    .buttonStyle(.plain)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 2)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    /// The longer durations and the infinite hold live in a menu, so the chip
    /// row stays four wide and "Until I turn it off" never again sits next to
    /// the screen control looking like its twin. While one of its durations
    /// runs, this chip is the countdown and the menu leads with "Turn off".
    private var moreChip: some View {
        Group {
            if DemoMode.isScreenshotRun {
                chip(moreChipTitle, active: menuPinActive) {}
            } else {
                Menu {
                    if menuPinActive {
                        Button("Turn off") { model.clearPin() }
                        Divider()
                    }
                    ForEach(Self.menuPins, id: \.self) { minutes in
                        Button("\(minutes / 60) hours") { model.pin(minutes: minutes) }
                    }
                    Divider()
                    Button("Until I turn it off") { model.pin(minutes: nil) }
                } label: {
                    Text(moreChipTitle)
                        .font(.system(size: 11.5, weight: .medium))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .background(menuPinActive ? accent.opacity(0.16) : Color.secondary.opacity(0.1))
                .foregroundStyle(menuPinActive ? accent : Color.primary)
                .clipShape(RoundedRectangle(cornerRadius: 7))
                .help("Longer holds: 3 to 8 hours, or until you turn it off")
            }
        }
    }

    private var screenOnRow: some View {
        HStack(spacing: 7) {
            if DemoMode.isScreenshotRun {
                DemoCheckbox(on: model.keepScreenOn, tint: accent)
                Text("Keep the screen on too")
                    .font(.system(size: 11.5))
            } else {
                Toggle(isOn: Binding(
                    get: { model.keepScreenOn },
                    set: { model.setScreenOn($0) }
                )) {
                    Text("Keep the screen on too")
                        .font(.system(size: 11.5))
                }
                .toggleStyle(.checkbox)
            }
            Spacer()
        }
        .help("The screen stays lit while anything holds the Mac awake. Without this, the screen can dim and lock while the Mac works underneath.")
    }

    /// Backed by the system Login Items list, so it stays in step with
    /// System Settings > General > Login Items.
    private var openAtLoginRow: some View {
        HStack(spacing: 7) {
            Toggle(isOn: Binding(
                get: { opensAtLogin },
                set: { setOpensAtLogin($0) }
            )) {
                Text("Open at login")
                    .font(.system(size: 11.5))
            }
            .toggleStyle(.checkbox)
            Spacer()
        }
        .onAppear { opensAtLogin = SMAppService.mainApp.status == .enabled }
        .help("Start Barista when you log in to your Mac.")
    }

    private var glyphRow: some View {
        HStack(spacing: 7) {
            Text("Menu bar icon")
                .font(.system(size: 11.5))
            Menu {
                ForEach(GlyphStyle.allCases) { style in
                    Button {
                        model.setGlyphStyle(style)
                    } label: {
                        Label {
                            Text(style.displayName)
                        } icon: {
                            if let image = GlyphRenderer.image(style, .active) {
                                Image(nsImage: image)
                            } else {
                                Image(systemName: "cup.and.saucer.fill")
                            }
                        }
                    }
                }
            } label: {
                Text(model.glyphStyle.displayName)
                    .font(.system(size: 11.5))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            Spacer()
        }
        .help("Pick the glyph Barista shows in the menu bar.")
    }

    private var notifyRow: some View {
        HStack(spacing: 7) {
            Toggle(isOn: Binding(
                get: { model.notifiesOnFinish },
                set: { model.setNotifiesOnFinish($0) }
            )) {
                Text("Notify when an agent finishes")
                    .font(.system(size: 11.5))
            }
            .toggleStyle(.checkbox)
            Spacer()
        }
        .help("A notification when an agent that worked for at least a minute starts waiting for you. Click it to open the agent's app.")
    }

    private func setOpensAtLogin(_ on: Bool) {
        do {
            if on {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            NSLog("Barista: could not change open at login: \(error)")
        }
        opensAtLogin = SMAppService.mainApp.status == .enabled
    }

    private var menuPinActive: Bool {
        if isInfinitePin() { return true }
        if let minutes = model.pinnedMinutes { return Self.menuPins.contains(minutes) }
        return false
    }

    private var moreChipTitle: String {
        if isInfinitePin() { return "Until off" }
        if let minutes = model.pinnedMinutes, Self.menuPins.contains(minutes),
           let until = model.pinnedUntil {
            return Self.remainingLabel(until: until)
        }
        return "More ▾"
    }

    /// "30 min" / "1 hr" / "2 hr" when idle; the remaining time while running.
    private func pinChipTitle(minutes: Int) -> String {
        guard isPinned(minutes: minutes), let until = model.pinnedUntil else {
            return Self.durationLabel(minutes)
        }
        return Self.remainingLabel(until: until)
    }

    private static func durationLabel(_ minutes: Int) -> String {
        minutes < 60 ? "\(minutes) min" : "\(minutes / 60) hr"
    }

    private static func durationHelp(_ minutes: Int) -> String {
        if minutes < 60 { return "\(minutes) minutes" }
        return minutes == 60 ? "1 hour" : "\(minutes / 60) hours"
    }

    private static func remainingLabel(until: Date) -> String {
        let remaining = max(1, Int((until.timeIntervalSinceNow + 59) / 60.0))
        if remaining < 60 { return "\(remaining) min" }
        let hours = remaining / 60, minutes = remaining % 60
        return minutes == 0 ? "\(hours) h" : "\(hours) h \(minutes) m"
    }

    // MARK: - Bits

    private func chip(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: .medium))
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
        }
        .buttonStyle(.plain)
        .background(active ? accent.opacity(0.16) : Color.secondary.opacity(0.1))
        .foregroundStyle(active ? accent : Color.primary)
        .clipShape(RoundedRectangle(cornerRadius: 7))
    }

    /// "caffeinate, xcodebuild + 1" for the collapsed other-holds row.
    static func holdNames(_ holds: [OtherHold]) -> String {
        var names: [String] = []
        for hold in holds where !names.contains(hold.process) { names.append(hold.process) }
        let shown = names.prefix(2).joined(separator: ", ")
        return names.count > 2 ? "\(shown) + \(names.count - 2)" : shown
    }

    private func ruleSubtitle(_ rule: Rule) -> String {
        switch rule.kind {
        case .whileAgentWorking:
            let n = model.sessions.filter { $0.ruleID == rule.id }.count
            return n == 0 ? "no sessions running" : "\(n) session\(n == 1 ? "" : "s") · holds while working"
        case .whileProcessRuns:
            return rule.enabled ? "running · holds until it exits" : "running · not holding"
        }
    }

    private func isPinned(minutes: Int) -> Bool {
        model.pinnedMinutes == minutes
    }

    private func isInfinitePin() -> Bool {
        model.pinnedUntil == .distantFuture
    }
}

/// A section header that opens and closes the rows under it.
struct CollapsibleHeader: View {
    let title: String
    let detail: String?
    @Binding var isOpen: Bool

    var body: some View {
        Button {
            withAnimation(.easeOut(duration: 0.15)) { isOpen.toggle() }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
                    .frame(width: 10)
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                if let detail, !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(.secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(isOpen ? "Hide \(title)" : "Show \(title)"))
    }
}
