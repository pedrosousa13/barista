import SwiftUI
import BaristaCore

protocol PowerControlling {
    func apply(_ decision: PowerDecision) -> Bool
    var holdsSystem: Bool { get }
}

extension AssertionController: PowerControlling {}

/// The app's single source of truth. A repeating timer kicks a scan that runs
/// on a background thread (see SessionScanner); its result is published back on
/// the main actor, which applies the power decision and drives the UI.
@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var sessions: [AgentSession] = []
    @Published private(set) var decision = decidePower(PowerInputs())
    @Published private(set) var runningBatchRuleIDs: [String] = []
    /// Sleep holds other processes own. Shown, never changed. Read only while
    /// the popover shows, so it can be stale while it is closed.
    @Published private(set) var otherHolds: [OtherHold] = []
    /// Set by the status bar controller. Opening reads other holds at once.
    var popoverVisible = false {
        didSet { if popoverVisible && !oldValue { refreshOtherHolds() } }
    }
    @Published private(set) var ledger: HoldLedger
    @Published var rules: [Rule] = Rule.defaults()
    /// Agent rules whose tool is on this Mac. Others stay hidden until a
    /// session shows up. Read once at launch.
    let installedAgentRuleIDs: Set<String> = DemoMode.enabled
        ? Set(AgentPresets.tier1.map { "agent." + $0.id })
        : Set(AgentPresets.installed().map { "agent." + $0.id })

    // User intent.
    @Published private(set) var keepScreenOn = false
    @Published private(set) var pinnedUntil: Date?
    @Published private(set) var pinnedMinutes: Int?     // chosen finite duration, for chip highlight
    @Published private(set) var restNow = false
    @Published private(set) var pausedUntil: Date?      // nil while paused = until you resume
    @Published private(set) var holdFailed = false      // the OS refused an assertion we wanted
    @Published private(set) var notifiesOnFinish: Bool
    /// macOS refused notification permission (switched off in System
    /// Settings, or blocked by the Mac's management profile).
    @Published private(set) var notificationsBlocked = false
    @Published private(set) var glyphStyle: GlyphStyle
    @Published private(set) var battery: BatteryReading?
    private var lowBattery = LowBatteryLatch()
    private let readBattery: () -> BatteryReading?
    private let readOtherHolds: () -> [OtherHold]
    private(set) var otherHoldsTask: Task<Void, Never>?

    // Only one detached scan can access the detector at a time.
    nonisolated(unsafe) private let scanEngine: SessionScanning
    private let controller: PowerControlling
    private let notifier: AgentNotifying
    /// When each session started its current working stretch.
    private var workingSince: [pid_t: Date] = [:]
    /// A working stretch must last this long before its end is worth a
    /// notification, so a quick reply or a sticky-window blip stays quiet.
    private let notifyAfterWorking: TimeInterval = 60
    private let defaults: UserDefaults
    private let now: () -> Date
    private let engine = RuleEngine()
    private var latestScan = SessionScanner.Output()
    private var lastAgentWorkingAt: Date?
    private let graceSeconds: TimeInterval = 600
    private var timer: Timer?
    private(set) var scanTask: Task<Void, Never>?

    /// Scan every 5 s while an agent works, a batch process runs or anything
    /// holds the Mac awake; every 10 s while every session waits, so a new
    /// turn shows up to 10 s late; every 30 s when no agent or batch process
    /// exists, so an idle Mac is not woken 12 times a minute for an empty
    /// answer. A new agent is then noticed up to 30 s late, well inside any
    /// sleep timer.
    private let activeScanInterval: TimeInterval = 5
    private let waitingScanInterval: TimeInterval = 10
    private let idleScanInterval: TimeInterval = 30
    private var scansAutomatically = false

    /// The running timer's interval, nil before the first schedule.
    var scheduledInterval: TimeInterval? { timer?.timeInterval }

    var scanInterval: TimeInterval {
        if sessions.contains(where: \.isWorking) || !runningBatchRuleIDs.isEmpty || decision.systemHold {
            return activeScanInterval
        }
        return sessions.isEmpty ? idleScanInterval : waitingScanInterval
    }

    init(scanEngine: SessionScanning = SessionScanner(),
         controller: PowerControlling = AssertionController(),
         notifier: AgentNotifying = SystemNotifier(),
         defaults: UserDefaults = .standard,
         now: @escaping () -> Date = Date.init,
         readBattery: @escaping () -> BatteryReading? = BatteryReading.current,
         readOtherHolds: @escaping () -> [OtherHold] = { OtherHolds.current() },
         startsAutomatically: Bool = true) {
        self.scanEngine = scanEngine
        self.controller = controller
        self.notifier = notifier
        self.defaults = defaults
        self.notifiesOnFinish = defaults.object(forKey: Self.notifyKey) as? Bool ?? false   // opt in: asks macOS for permission
        self.glyphStyle = defaults.string(forKey: Self.glyphKey).flatMap(GlyphStyle.init(rawValue:)) ?? .standard
        self.now = now
        self.readBattery = readBattery
        self.readOtherHolds = readOtherHolds
        self.ledger = Self.loadLedger(defaults: defaults)
        let disabled = Set(defaults.stringArray(forKey: Self.disabledRulesKey) ?? [])
        self.rules = Rule.defaults().map { rule in
            var rule = rule
            if disabled.contains(rule.id) { rule.enabled = false }
            return rule
        }
        guard startsAutomatically else { return }
        if notifiesOnFinish && !DemoMode.enabled { notifier.requestPermission(noteAuthorization) }
        scansAutomatically = true
        tick()
        scheduleTimer()
    }

    /// (Re)creates the repeating scan timer when the interval should change.
    private func scheduleTimer() {
        guard scansAutomatically, timer?.timeInterval != scanInterval else { return }
        timer?.invalidate()
        let timer = Timer(timeInterval: scanInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        timer.tolerance = max(1, scanInterval / 10)   // let macOS coalesce wakeups
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    // MARK: - Intents

    /// Pin the Mac awake. `minutes == nil` means indefinitely.
    func pin(minutes: Int?) {
        restNow = false
        holdFailed = false
        if let minutes {
            pinnedUntil = now().addingTimeInterval(Double(minutes) * 60)
            pinnedMinutes = minutes
        } else {
            pinnedUntil = .distantFuture
            pinnedMinutes = nil
        }
        tick()
    }

    func clearPin() {
        pinnedUntil = nil
        pinnedMinutes = nil
        tick()
    }

    /// The screen modifier: keep the display lit while anything holds the Mac
    /// awake. On with nothing else holding, it is an until-off hold by itself.
    func setScreenOn(_ on: Bool) {
        keepScreenOn = on
        if on { restNow = false }
        tick()
    }

    /// Pause. `minutes == nil` means until you resume.
    func rest(minutes: Int? = nil) {
        restNow = true
        pausedUntil = minutes.map { now().addingTimeInterval(Double($0) * 60) }
        keepScreenOn = false
        pinnedUntil = nil
        pinnedMinutes = nil
        tick()
    }

    func resume() {
        restNow = false
        pausedUntil = nil
        tick()
    }

    /// Bring forward the app a session runs in, else show its folder.
    func reveal(_ session: AgentSession) {
        SessionOpener.open(hostBundlePath: session.hostBundlePath, folder: session.folder)
    }

    func setGlyphStyle(_ style: GlyphStyle) {
        glyphStyle = style
        defaults.set(style.rawValue, forKey: Self.glyphKey)
    }

    func sendTestNotification() {
        notifier.sendTest(noteAuthorization)
    }

    private func noteAuthorization(_ allowed: Bool) {
        if notificationsBlocked == allowed { notificationsBlocked = !allowed }
    }

    func setNotifiesOnFinish(_ on: Bool) {
        notifiesOnFinish = on
        defaults.set(on, forKey: Self.notifyKey)
        if on { notifier.requestPermission(noteAuthorization) } else { notificationsBlocked = false }
    }

    func setRule(id: String, enabled: Bool) {
        guard let index = rules.firstIndex(where: { $0.id == id }) else { return }
        rules[index].enabled = enabled
        defaults.set(rules.filter { !$0.enabled }.map(\.id), forKey: Self.disabledRulesKey)
        tick()
    }

    // MARK: - The loop

    func tick() {
        // Marketing screenshot mode: fixed hypothetical sessions, no scan, no
        // assertion touched. See DemoMode.
        if DemoMode.enabled {
            sessions = DemoMode.sessions()
            decision = decidePower(DemoMode.inputs())
            runningBatchRuleIDs = []
            return
        }

        applyPower()
        if popoverVisible { refreshOtherHolds() }

        // One scan at a time; a slow scan never stacks up behind the timer.
        guard scanTask == nil else { return }

        let rules = self.rules
        let scannedAt = now()

        scanTask = Task { [weak self, scanEngine] in
            let output = await Task.detached(priority: .utility) {
                scanEngine.run(rules: rules, now: scannedAt)
            }.value
            guard let self else { return }
            self.latestScan = output
            self.applyPower()
            self.scanTask = nil
        }
    }

    /// One IPC to powerd, off the main actor, one read at a time.
    private func refreshOtherHolds() {
        guard !DemoMode.enabled, otherHoldsTask == nil else { return }
        let read = readOtherHolds
        otherHoldsTask = Task { [weak self] in
            let holds = await Task.detached(priority: .utility) { read() }.value
            guard let self else { return }
            if holds != self.otherHolds { self.otherHolds = holds }
            self.otherHoldsTask = nil
        }
    }

    private func applyPower() {
        let now = now()
        if let until = pinnedUntil, until <= now, until < .distantFuture {
            pinnedUntil = nil
            pinnedMinutes = nil
        }
        if restNow, let until = pausedUntil, until <= now {
            restNow = false
            pausedUntil = nil
        }

        let result = engine.evaluate(rules: rules, processes: latestScan.processes,
                                     workingPIDs: latestScan.workingPIDs)
        var newSessions = engine.sessions(
            rules: rules, processes: latestScan.processes, workingPIDs: latestScan.workingPIDs,
            lastActive: { latestScan.lastActive[$0] }
        )
        for index in newSessions.indices {
            let details = latestScan.details[newSessions[index].pid]
            newSessions[index].title = details?.title
            newSessions[index].host = details?.host
            newSessions[index].hostBundlePath = details?.hostBundlePath
            newSessions[index].account = details?.account
            newSessions[index].activity = details?.activity
        }
        noticeFinishedSessions(newSessions, now: now)
        // Publish only real changes, so an unchanged scan does not redraw the
        // popover. A working session's lastActive moves every scan and is not shown.
        if !Self.sameIgnoringLastActive(newSessions, sessions) { sessions = newSessions }
        if result.runningBatchRuleIDs != runningBatchRuleIDs { runningBatchRuleIDs = result.runningBatchRuleIDs }
        if result.workingSessionCount > 0 { lastAgentWorkingAt = now }
        let graceActive = result.agentHolds.isEmpty && lastAgentWorkingAt.map {
            now.timeIntervalSince($0) <= graceSeconds
        } == true

        let reading = readBattery()
        if reading != battery { battery = reading }
        lowBattery.update(reading)

        let newDecision = decidePower(PowerInputs(
            restNow: restNow, lowBattery: lowBattery.isLow, pinnedUntil: pinnedUntil, keepScreenOn: keepScreenOn,
            agentHolds: result.agentHolds, processHolds: result.processHolds,
            workingCount: result.workingSessionCount, graceActive: graceActive,
            graceUntil: graceActive ? lastAgentWorkingAt?.addingTimeInterval(graceSeconds) : nil,
            now: now
        ))
        if newDecision != decision { decision = newDecision }
        let failed = !controller.apply(decision)
        if failed != holdFailed { holdFailed = failed }
        scheduleTimer()
        recordLedger(held: controller.holdsSystem)
    }

    static func sameIgnoringLastActive(_ a: [AgentSession], _ b: [AgentSession]) -> Bool {
        a.count == b.count && zip(a, b).allSatisfy { x, y in
            x.pid == y.pid && x.ppid == y.ppid && x.ruleID == y.ruleID && x.processName == y.processName
                && x.displayName == y.displayName && x.folder == y.folder && x.isWorking == y.isWorking
                && x.startedAt == y.startedAt && x.title == y.title && x.host == y.host
                && x.hostBundlePath == y.hostBundlePath && x.account == y.account && x.activity == y.activity
        }
    }

    /// Notify when a session that worked for at least a minute turns to
    /// waiting. A session that exits is not reported.
    private func noticeFinishedSessions(_ sessions: [AgentSession], now: Date) {
        var next: [pid_t: Date] = [:]
        for session in sessions {
            if session.isWorking {
                next[session.pid] = workingSince[session.pid] ?? now
            } else if let since = workingSince[session.pid], now.timeIntervalSince(since) >= notifyAfterWorking,
                      notifiesOnFinish, !restNow {
                notifier.agentFinished(session)
            }
        }
        workingSince = next
    }

    // MARK: - Derived UI state

    var iconSymbol: String {
        if holdFailed { return "exclamationmark.triangle.fill" }
        switch decision.iconState {
        case .working, .holding, .reviewing: return "cup.and.saucer.fill"
        case .idle: return "cup.and.saucer"
        case .suppressed: return "zzz"
        }
    }

    /// The picked glyph drawn for the current state, or nil to use `iconSymbol`
    /// (the classic SF Symbols cup, or the warning when a hold failed).
    var iconImage: NSImage? {
        guard !holdFailed else { return nil }
        let state: GlyphState
        switch decision.iconState {
        case .working, .holding, .reviewing: state = .active
        case .idle: state = .idle
        case .suppressed: state = .paused
        }
        return GlyphRenderer.image(glyphStyle, state)
    }

    var iconCount: Int? {
        (decision.iconState == .working && decision.workingCount > 0) ? decision.workingCount : nil
    }

    var headline: String {
        if holdFailed {
            return "Could not hold the Mac awake. Check Energy settings or permissions."
        }
        let base: String
        switch decision.iconState {
        case .idle:
            base = "Everything is waiting on you. Mac sleeps normally."
        case .working:
            // A batch-rule hold (e.g. ffmpeg) drives .working with zero agents;
            // fall back to its reason instead of "0 agents working".
            if decision.workingCount == 0 {
                base = decision.reasons.first.map { "\($0). Mac stays awake." } ?? "Mac stays awake."
            } else {
                base = decision.workingCount == 1
                    ? "1 agent working. Mac stays awake."
                    : "\(decision.workingCount) agents working. Mac stays awake."
            }
        case .holding:
            base = decision.reasons.first ?? "Holding this Mac awake."
        case .reviewing:
            base = "Screen on. Mac stays awake, screen won't dim."
        case .suppressed:
            if !restNow, let percent = battery?.percent {
                base = "Battery at \(percent)%. Barista lets the Mac sleep until you plug in."
            } else {
                base = pauseLine
            }
        }
        // The screen modifier is worth a word wherever it is not the headline.
        return decision.displayHold && decision.iconState != .reviewing
            ? base + " · screen on" : base
    }

    /// "Paused for another 42 min." or "Paused until you resume."
    var pauseLine: String {
        guard let until = pausedUntil else { return "Paused. Barista won't keep the Mac awake until you resume." }
        let minutes = max(1, Int((until.timeIntervalSince(now()) / 60).rounded(.up)))
        return "Paused for another \(minutes) min. The Mac sleeps normally."
    }

    var workingCount: Int { sessions.filter(\.isWorking).count }
    var waitingCount: Int { sessions.filter { !$0.isWorking }.count }

    // MARK: - Awake ledger

    private static let ledgerKey = "holdLedger"
    /// Rule switches are preferences and survive a relaunch. Holds (timers,
    /// the screen switch, Pause) are not saved, so a login never starts one.
    private static let disabledRulesKey = "disabledRuleIDs"
    private static let notifyKey = "notifyOnFinish"
    private static let glyphKey = "menuBarGlyph"

    /// One honest, falsifiable line: how long Barista actually held the Mac
    /// awake over the trailing day, and how often it let go. Hidden until an
    /// hour of history exists so it never shows "2 min of the last 2 min".
    var ledgerLine: String? {
        if DemoMode.enabled { return "Awake 2.9 h of the last 10 h · released 14 times" }
        let s = ledger.summary(now: now())
        guard s.spanSeconds >= 3600 else { return nil }
        let released = s.releaseCount == 1 ? "released once" : "released \(s.releaseCount) times"
        return "Awake \(Self.hours(s.heldSeconds)) of the last \(Self.hours(s.spanSeconds)) · \(released)"
    }

    private func recordLedger(held: Bool) {
        // Mutate a copy: an in-place change to a @Published value publishes
        // even when nothing changed.
        var updated = ledger
        updated.record(held: held, at: now())
        guard updated != ledger else { return }
        ledger = updated
        if let data = try? JSONEncoder().encode(ledger) {
            defaults.set(data, forKey: Self.ledgerKey)
        }
    }

    private static func loadLedger(defaults: UserDefaults) -> HoldLedger {
        guard let data = defaults.data(forKey: ledgerKey),
              let stored = try? JSONDecoder().decode(HoldLedger.self, from: data) else {
            return HoldLedger()
        }
        return stored
    }

    private static func hours(_ seconds: TimeInterval) -> String {
        seconds < 3600 ? "\(max(1, Int(seconds / 60))) min"
                       : String(format: "%.1f h", seconds / 3600)
    }
}
