import SwiftUI
import AppKit
import BaristaCore

/// The popover shown when the menu bar cup is clicked. Header verdict, the
/// rules and the sessions they cover, then the "right now" intent chips.
struct PopoverView: View {
    @EnvironmentObject private var model: AppModel
    @State private var hoveredSession: pid_t?
    /// Agents whose full session list is shown, past the first five.
    @State private var expandedRules: Set<String> = []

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
        .frame(width: 340)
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
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(model.headline)
                    .font(.system(size: 13, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                statusPill
            }
            if let line = model.ledgerLine {
                Text(line)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 10)
    }

    /// One word for the Mac's state: Awake, Can sleep, or Paused.
    private var statusPill: some View {
        let (label, tint): (String, Color) = model.restNow ? ("Paused", .secondary)
            : model.decision.systemHold ? ("Awake", accent) : ("Can sleep", .secondary)
        return Text(label)
            .font(.system(size: 10.5, weight: .semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .foregroundStyle(tint)
            .background(Capsule().fill(tint.opacity(0.16)))
            .fixedSize()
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
        .padding(16)
    }

    /// Cap visible sessions per rule so 20 or 30 agents stay usable. Sessions
    /// are already sorted working-first, so the shown ones are the ones you act
    /// on; the rest collapse into a "+ N more" row. Rendered as a plain stack:
    /// a ScrollView here collapses to zero height inside a menu bar popover,
    /// and the per-rule cap already bounds the height.
    private let maxSessionsShown = 5

    /// The popover shows what is running now: agents with a session and
    /// batch tools whose process exists. Switching agents on and off lives in
    /// Settings.
    private var visibleRules: [Rule] {
        model.rules.filter { rule in
            switch rule.kind {
            case .whileAgentWorking: return model.sessions.contains { $0.ruleID == rule.id }
            case .whileProcessRuns: return model.runningBatchRuleIDs.contains(rule.id)
            }
        }
    }

    private var rulesAndSessions: some View {
        VStack(alignment: .leading, spacing: 0) {
            if visibleRules.isEmpty {
                Text("No agents running. The Mac sleeps on its normal schedule.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
            }
            ForEach(visibleRules) { rule in
                ruleRow(rule)
                let ruleSessions = model.sessions.filter { $0.ruleID == rule.id }
                let expanded = expandedRules.contains(rule.id)
                ForEach(expanded ? Array(ruleSessions) : Array(ruleSessions.prefix(maxSessionsShown))) { session in
                    sessionRow(session)
                }
                if ruleSessions.count > maxSessionsShown {
                    moreRow(ruleID: rule.id, expanded: expanded,
                            hidden: ruleSessions.count - maxSessionsShown,
                            hiddenWorking: ruleSessions.dropFirst(maxSessionsShown).filter(\.isWorking).count)
                }
            }
        }
        .padding(.vertical, 4)
    }

    /// Holds Barista does not own, so "why is my Mac still awake" has an
    /// answer even when Barista is paused.
    private var otherHoldsSection: some View {
        VStack(alignment: .leading, spacing: 5) {
            sectionLabel("Also keeping the Mac awake")
            ForEach(model.otherHolds.prefix(3)) { hold in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(hold.process)
                        .font(.system(size: 12, weight: .medium))
                    Text(hold.name)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 0)
                    if hold.keepsDisplayOn {
                        Image(systemName: "display")
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                            .help("Keeps the screen on too")
                    }
                }
                .help([hold.onBehalfOf.map { "For \($0)." }, "pid \(hold.pid): \(hold.name)"].compactMap { $0 }.joined(separator: " "))
            }
            if model.otherHolds.count > 3 {
                Text("+ \(model.otherHolds.count - 3) more")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    /// "+ 3 more (1 working)" shows the rest of an agent's sessions;
    /// "Show fewer" folds them back.
    private func moreRow(ruleID: String, expanded: Bool, hidden: Int, hiddenWorking: Int) -> some View {
        Button {
            if expanded { expandedRules.remove(ruleID) } else { expandedRules.insert(ruleID) }
            NotificationCenter.default.post(name: .baristaPopoverLayoutChanged, object: nil)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: expanded ? "chevron.up" : "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .frame(width: 7)
                Text(expanded ? "Show fewer"
                     : hiddenWorking > 0 ? "\(hidden) more (\(hiddenWorking) working)" : "\(hidden) more")
                    .font(.system(size: 11.5))
                Spacer()
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .frame(minHeight: 26)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .padding(.horizontal, 8)
    }

    private func ruleRow(_ rule: Rule) -> some View {
        HStack(spacing: 6) {
            sectionLabel(rule.displayName)
            Text(ruleSubtitle(rule))
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 3)
    }

    private func sessionRow(_ session: AgentSession) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            // Filled while working, a hollow ring while waiting for you.
            Group {
                if session.isWorking {
                    Circle().fill(accent)
                } else {
                    Circle().strokeBorder(Color.secondary.opacity(0.7), lineWidth: 1.3)
                }
            }
            .frame(width: 7, height: 7)
            .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
            VStack(alignment: .leading, spacing: 1) {
                Text(sessionName(session))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(session.isWorking ? Color.primary : Color.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                // Longest variant that fits on one line; the last one truncates.
                let variants = sessionDetailVariants(session)
                if !variants.isEmpty {
                    ViewThatFits(in: .horizontal) {
                        ForEach(variants, id: \.self) { detail in
                            Text(detail).lineLimit(1)
                        }
                    }
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                }
            }
            Spacer(minLength: 0)
            if !session.isWorking {
                Text("waiting")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 6)
            .fill(hoveredSession == session.pid ? Color.primary.opacity(0.07) : .clear))
        .padding(.horizontal, 8)
        .contentShape(Rectangle())
        .onHover { hoveredSession = $0 ? session.pid : (hoveredSession == session.pid ? nil : hoveredSession) }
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
    /// first that fits: "xcodebuild running · T3 Code · personal ·
    /// checkout-service", then without the host app, then without the folder.
    /// The running command and account always stay. State is the dot.
    func sessionDetailVariants(_ session: AgentSession) -> [String] {
        let folder = session.title?.isEmpty == false && !session.folderLabel.isEmpty ? session.folderLabel : nil
        func line(host: Bool, folder includeFolder: Bool) -> String {
            [session.activity, host ? session.host : nil, session.account,
             includeFolder ? folder : nil]
                .compactMap { $0 }
                .joined(separator: " · ")
        }
        var variants: [String] = []
        for candidate in [line(host: true, folder: true), line(host: false, folder: true),
                          line(host: false, folder: false)] where !candidate.isEmpty && !variants.contains(candidate) {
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
        VStack(alignment: .leading, spacing: 8) {
            sectionLabel("Keep awake")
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
            Divider()
                .padding(.top, 4)
            HStack(spacing: 2) {
                if DemoMode.isScreenshotRun {
                    // ImageRenderer cannot draw a Menu.
                    footerLabel("Pause", systemImage: "pause.circle")
                } else {
                    Menu {
                        Button("For 30 minutes") { model.rest(minutes: 30) }
                        Button("For 1 hour") { model.rest(minutes: 60) }
                        Button("For 2 hours") { model.rest(minutes: 120) }
                        Divider()
                        Button("Until I resume") { model.rest() }
                    } label: {
                        footerLabel("Pause", systemImage: "pause.circle")
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("Stop keeping the Mac awake for a while. The Mac sleeps on its normal schedule, then Barista resumes.")
                }
                Spacer()
                footerButton("Settings…", systemImage: "gearshape") {
                    NotificationCenter.default.post(name: .baristaOpenSettings, object: nil)
                }
                .keyboardShortcut(",", modifiers: .command)
                .help("Open Barista settings (⌘,)")
                footerButton("Quit", systemImage: "power") { NSApplication.shared.terminate(nil) }
                    .keyboardShortcut("q", modifiers: .command)
                    .help("Quit Barista (⌘Q)")
            }
            .padding(.horizontal, -8)
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 8)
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
                .focusable(false)
                .background(menuPinActive ? accent.opacity(0.16) : Color.secondary.opacity(0.1))
                .foregroundStyle(menuPinActive ? accent : Color.primary)
                .clipShape(RoundedRectangle(cornerRadius: 8))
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

    /// A footer action with a full-height click target, not just its text.
    private func footerButton(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            footerLabel(title, systemImage: systemImage)
        }
        .buttonStyle(.plain)
        .focusable(false)
    }

    private func footerLabel(_ title: String, systemImage: String) -> some View {
        Label(title, systemImage: systemImage)
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .frame(minHeight: 30)
            .contentShape(Rectangle())
    }

    /// The one style for every section heading in the popover.
    private func sectionLabel(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.system(size: 10, weight: .semibold))
            .tracking(0.6)
            .foregroundStyle(.secondary)
    }

    private func chip(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .padding(.horizontal, 11)
                .padding(.vertical, 5)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .background(active ? accent.opacity(0.16) : Color.secondary.opacity(0.1))
        .foregroundStyle(active ? accent : Color.primary)
        .clipShape(RoundedRectangle(cornerRadius: 7))
    }

    private func ruleSubtitle(_ rule: Rule) -> String {
        switch rule.kind {
        case .whileAgentWorking:
            let n = model.sessions.filter { $0.ruleID == rule.id }.count
            let working = model.sessions.filter { $0.ruleID == rule.id && $0.isWorking }.count
            return working == 0 ? "\(n) waiting" : "\(working) of \(n) working"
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
