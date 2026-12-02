import Combine
import XCTest
import BaristaCore
@testable import Barista

@MainActor
final class AppModelTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite: String!
    private var scanner: BlockingScanner!
    private var controller: TestController!
    private var clock: Date!
    private var battery: BatteryReading?
    private var model: AppModel!

    override func setUp() async throws {
        suite = "BaristaTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        scanner = BlockingScanner()
        controller = TestController()
        clock = Date(timeIntervalSince1970: 1_700_000_000)
        model = AppModel(scanEngine: scanner, controller: controller, defaults: defaults,
                         now: { [unowned self] in self.clock }, readBattery: { [unowned self] in self.battery }, startsAutomatically: false)
    }

    override func tearDown() async throws {
        scanner.finish()
        await model.scanTask?.value
        defaults.removePersistentDomain(forName: suite)
        model = nil
    }

    func testPauseReleasesImmediatelyAndSurvivesWorkingScan() async {
        model.pin(minutes: nil)
        await scanner.waitUntilStarted()
        XCTAssertTrue(controller.holdsSystem)

        model.rest()
        XCTAssertFalse(controller.holdsSystem)
        XCTAssertEqual(model.decision.iconState, .suppressed)

        await finishScan(workingAgent())
        XCTAssertFalse(controller.holdsSystem)
        XCTAssertFalse(controller.holdsDisplay)
        XCTAssertEqual(model.decision.iconState, .suppressed)
        XCTAssertTrue(model.sessions.first?.isWorking == true)
    }

    func testPinStartsDuringScanAndSurvivesIdleResult() async {
        model.tick()
        await scanner.waitUntilStarted()
        model.pin(minutes: 30)
        XCTAssertTrue(controller.holdsSystem)

        await finishScan()
        XCTAssertTrue(controller.holdsSystem)
        XCTAssertEqual(model.pinnedMinutes, 30)
        XCTAssertEqual(model.decision.iconState, .holding)
    }

    func testClearingPinDuringScanReleasesImmediately() async {
        model.pin(minutes: 30)
        await scanner.waitUntilStarted()
        model.clearPin()
        XCTAssertFalse(controller.holdsSystem)

        await finishScan()
        XCTAssertFalse(controller.holdsSystem)
        XCTAssertNil(model.pinnedUntil)
    }

    func testScreenOffSurvivesScanCompletion() async {
        model.setScreenOn(true)
        await scanner.waitUntilStarted()
        XCTAssertTrue(controller.holdsDisplay)

        model.setScreenOn(false)
        XCTAssertFalse(controller.holdsDisplay)
        XCTAssertFalse(controller.holdsSystem)

        await finishScan()
        XCTAssertFalse(controller.holdsDisplay)
        XCTAssertFalse(controller.holdsSystem)
    }

    func testTimerExpiresAtCompletionTime() async {
        model.pin(minutes: 1)
        await scanner.waitUntilStarted()
        clock = clock.addingTimeInterval(61)

        await finishScan()
        XCTAssertNil(model.pinnedUntil)
        XCTAssertNil(model.pinnedMinutes)
        XCTAssertFalse(controller.holdsSystem)
    }

    func testRuleDisabledDuringScanCannotCreateHold() async {
        model.tick()
        await scanner.waitUntilStarted()
        model.setRule(id: "agent.claude", enabled: false)

        await finishScan(workingAgent())
        XCTAssertTrue(model.sessions.isEmpty)
        XCTAssertFalse(controller.holdsSystem)
        XCTAssertEqual(model.decision.workingCount, 0)
    }

    func testRepeatedControlsKeepOneScanInFlight() async {
        model.tick()
        await scanner.waitUntilStarted()
        model.pin(minutes: 30)
        model.rest()
        model.resume()
        model.setScreenOn(true)
        model.tick()

        await finishScan()
        XCTAssertEqual(scanner.calls, 1)
        XCTAssertTrue(controller.holdsDisplay)
        XCTAssertEqual(model.decision.iconState, .reviewing)
    }

    func testAutomaticHoldKeepsGraceThenReleases() async {
        model.tick()
        await scanner.waitUntilStarted()
        await finishScan(workingAgent())
        XCTAssertEqual(model.decision.iconState, .working)

        clock = clock.addingTimeInterval(5)
        scanner.finish()
        model.tick()
        await model.scanTask?.value
        XCTAssertTrue(controller.holdsSystem)
        XCTAssertEqual(model.decision.iconState, .holding)

        clock = clock.addingTimeInterval(601)
        model.tick()
        await model.scanTask?.value
        XCTAssertFalse(controller.holdsSystem)
        XCTAssertEqual(model.decision.iconState, .idle)
    }

    func testDisablingCachedBatchRuleReleasesImmediately() async {
        model.tick()
        await scanner.waitUntilStarted()
        let process = ScannedProcess(pid: 43, ppid: 1, name: "ffmpeg", cpuNanos: 0,
                                     startTime: clock, cwd: "")
        await finishScan(.init(processes: [process]))
        XCTAssertTrue(controller.holdsSystem)

        model.setRule(id: "batch.ffmpeg", enabled: false)
        XCTAssertFalse(controller.holdsSystem)
        await model.scanTask?.value
        XCTAssertFalse(controller.holdsSystem)
        XCTAssertEqual(model.runningBatchRuleIDs, ["batch.ffmpeg"])
    }

    func testFailedAssertionDoesNotCountAsHeld() async {
        controller.refuseHold = true
        model.pin(minutes: 30)
        await scanner.waitUntilStarted()

        await finishScan()
        XCTAssertTrue(model.holdFailed)
        XCTAssertTrue(model.decision.systemHold)
        XCTAssertFalse(controller.holdsSystem)
        clock = clock.addingTimeInterval(120)
        XCTAssertEqual(model.ledger.summary(now: clock).heldSeconds, 0)
    }

    private func finishScan(_ output: SessionScanner.Output = .init()) async {
        let task = model.scanTask
        scanner.finish(output)
        await task?.value
    }

    private func workingAgent() -> SessionScanner.Output {
        let process = ScannedProcess(pid: 42, ppid: 1, name: "claude", cpuNanos: 0,
                                     startTime: clock, cwd: "/tmp/example-project")
        return .init(processes: [process], workingPIDs: [42], lastActive: [42: clock])
    }

    private func waitingAgent() -> SessionScanner.Output {
        var output = workingAgent()
        output.workingPIDs = []
        return output
    }

    func testScansSlowlyOnlyWhenNothingIsWatched() async {
        model.tick()
        await finishScan()
        XCTAssertEqual(model.scanInterval, 30)

        model.tick()
        await finishScan(waitingAgent())
        XCTAssertEqual(model.scanInterval, 10, "every session waiting")

        model.tick()
        await finishScan(workingAgent())
        XCTAssertEqual(model.scanInterval, 5)

        model.rest()
        model.tick()
        await finishScan(SessionScanner.Output())
        XCTAssertEqual(model.scanInterval, 30)
        model.pin(minutes: 30)
        XCTAssertEqual(model.scanInterval, 5, "a hold keeps the fast interval")
        await finishScan()
    }

    func testTimerFollowsTheInterval() async {
        scanner.finish()   // every scan returns at once with this output
        let auto = AppModel(scanEngine: scanner, controller: controller, defaults: defaults,
                            now: { [unowned self] in self.clock }, readBattery: { [unowned self] in self.battery }, startsAutomatically: true)
        await auto.scanTask?.value
        XCTAssertEqual(auto.scheduledInterval, 30)

        scanner.finish(waitingAgent())
        auto.tick()
        await auto.scanTask?.value
        XCTAssertEqual(auto.scheduledInterval, 10)

        scanner.finish(workingAgent())
        auto.tick()
        await auto.scanTask?.value
        XCTAssertEqual(auto.scheduledInterval, 5)

        scanner.finish()
        auto.rest()
        await auto.scanTask?.value
        XCTAssertEqual(auto.scheduledInterval, 30)
    }
}

private final class TestController: PowerControlling {
    var holdsSystem = false
    var holdsDisplay = false
    var refuseHold = false

    func apply(_ decision: PowerDecision) -> Bool {
        holdsSystem = decision.systemHold && !refuseHold
        holdsDisplay = decision.displayHold && !refuseHold
        return !refuseHold || (!decision.systemHold && !decision.displayHold)
    }
}

private final class BlockingScanner: SessionScanning {
    private let condition = NSCondition()
    private let started = XCTestExpectation(description: "scan started")
    private var output: SessionScanner.Output?
    private(set) var calls = 0

    func run(rules: [Rule], now: Date) -> SessionScanner.Output {
        condition.lock()
        defer { condition.unlock() }
        calls += 1
        started.fulfill()
        while output == nil { condition.wait() }
        return output!
    }

    func waitUntilStarted() async {
        let result = await XCTWaiter.fulfillment(of: [started], timeout: 5)
        XCTAssertEqual(result, .completed)
    }

    func finish(_ result: SessionScanner.Output = .init()) {
        condition.lock()
        defer { condition.unlock() }
        output = result
        condition.broadcast()
    }
}

final class SessionScannerHelperTests: XCTestCase {
    func testRecognizesClaudeHelpers() {
        XCTAssertTrue(SessionScanner.isClaudeHelper(["/usr/local/bin/claude", "daemon", "run"]))
        XCTAssertTrue(SessionScanner.isClaudeHelper(["claude bg-pty-host", "--bg-pty-host", "/tmp/x.sock"]))
        XCTAssertTrue(SessionScanner.isClaudeHelper(["claude bg-spare", "--bg-spare", "/tmp/y.sock"]))
        XCTAssertTrue(SessionScanner.isClaudeHelper(["ugrep", "-G", "--ignore-files"]))
        XCTAssertFalse(SessionScanner.isClaudeHelper(["claude", "--output-format", "stream-json"]))
        XCTAssertFalse(SessionScanner.isClaudeHelper(["/Users/me/.local/share/claude/versions/2.1.332", "--resume"]))
        // A wrapper or symlink under another name is still a session.
        XCTAssertFalse(SessionScanner.isClaudeHelper(["cc", "--continue"]))
        XCTAssertFalse(SessionScanner.isClaudeHelper([]))
    }

    func testReadsClaudeSessionIDFromArguments() {
        XCTAssertEqual(SessionScanner.claudeSessionID(["claude", "--session-id=abc"]), "abc")
        XCTAssertEqual(SessionScanner.claudeSessionID(["claude", "--resume", "def", "--verbose"]), "def")
        XCTAssertNil(SessionScanner.claudeSessionID(["claude", "--resume", "--verbose"]))
        XCTAssertNil(SessionScanner.claudeSessionID(["claude"]))
    }

    func testRecognizesCodexTools() {
        XCTAssertTrue(SessionScanner.isCodexTool("codex-code-mode-host"))
        XCTAssertTrue(SessionScanner.isCodexTool("codex-exec-server"))
        XCTAssertFalse(SessionScanner.isCodexTool("codex"))
        XCTAssertFalse(SessionScanner.isCodexTool("codex-aarch64-apple-darwin"))
    }

    func testRecognizesCodexSupervisor() {
        XCTAssertTrue(SessionScanner.isCodexHelper(["/x/codex", "app-server", "daemon", "pid-update-loop"]))
        XCTAssertFalse(SessionScanner.isCodexHelper(["/x/codex", "app-server", "--listen", "unix://"]))
        XCTAssertFalse(SessionScanner.isCodexHelper(["codex"]))
    }

    func testFindsHostAppAmongAncestors() {
        func proc(_ pid: pid_t, _ ppid: pid_t, _ path: String) -> ScannedProcess {
            ScannedProcess(pid: pid, ppid: ppid, name: (path as NSString).lastPathComponent, path: path,
                           cpuNanos: 0, startTime: Date(), cwd: "")
        }
        let app = proc(10, 1, "/Applications/T3 Code (Nightly).app/Contents/MacOS/T3 Code (Nightly)")
        let shell = proc(11, 10, "/bin/zsh")
        let agent = proc(12, 11, "/usr/local/bin/claude")
        let daemon = proc(13, 1, "/usr/local/bin/claude")
        let byPID = Dictionary(uniqueKeysWithValues: [app, shell, agent, daemon].map { ($0.pid, $0) })
        XCTAssertEqual(SessionScanner.hostApp(of: agent, in: byPID), "T3 Code (Nightly)")
        XCTAssertNil(SessionScanner.hostApp(of: daemon, in: byPID))

        let helper = proc(20, 10, "/Applications/Visual Studio Code.app/Contents/Frameworks/Code Helper (Plugin).app/Contents/MacOS/Code Helper (Plugin)")
        let vscodeAgent = proc(21, 20, "/usr/local/bin/claude")
        var withHelper = byPID; withHelper[20] = helper; withHelper[21] = vscodeAgent
        XCTAssertEqual(SessionScanner.hostApp(of: vscodeAgent, in: withHelper), "Visual Studio Code")
        XCTAssertEqual(SessionScanner.hostAppPath(of: vscodeAgent, in: withHelper), "/Applications/Visual Studio Code.app")
    }

    func testHostAppWalksPastUnreadableLoginAndMapsHelperToOwner() {
        func proc(_ pid: pid_t, _ ppid: pid_t, _ path: String) -> ScannedProcess {
            ScannedProcess(pid: pid, ppid: ppid, name: (path as NSString).lastPathComponent, path: path,
                           cpuNanos: 0, startTime: Date(), cwd: "")
        }
        // Rex: claude -> zsh -> /usr/bin/login (root, not in snapshot) -> Rex Server helper.
        let server = proc(30, 1, "/Users/me/Library/Application Support/rex/Rex Server.app/Contents/MacOS/rex")
        let shell = proc(32, 31, "/bin/zsh")
        let agent = proc(33, 32, "/usr/local/bin/claude")
        let byPID = Dictionary(uniqueKeysWithValues: [server, shell, agent].map { ($0.pid, $0) })
        let parents: [pid_t: pid_t] = [31: 30]
        XCTAssertNil(SessionScanner.hostAppPath(of: agent, in: byPID, parentOf: { _ in nil }))
        XCTAssertEqual(SessionScanner.hostAppPath(of: agent, in: byPID, parentOf: { parents[$0] }),
                       "/Users/me/Library/Application Support/rex/Rex Server.app")
        XCTAssertEqual(SessionScanner.hostAppPath(of: agent, in: byPID, parentOf: { parents[$0] },
                                                  ownerApp: { _ in "/Applications/Rex.app" }),
                       "/Applications/Rex.app")
    }

    func testOwningAppIgnoresNonHelpers() {
        // A regular app bundle (no LSUIElement) is its own host.
        XCTAssertNil(SessionScanner.owningApp(ofHelper: "/System/Applications/Calculator.app",
                                              runningApps: { [("com.apple", "/x.app")] }))
    }

    func testLabelsClaudeAccounts() {
        XCTAssertEqual(SessionScanner.accountLabel(configDir: NSHomeDirectory() + "/.claude-personal"), "personal")
        XCTAssertEqual(SessionScanner.accountLabel(configDir: "/Volumes/work/claude-config"), "claude-config")
        XCTAssertEqual(SessionScanner.accountLabel(configDir: NSHomeDirectory() + "/.claude-work/"), "work")
        XCTAssertNil(SessionScanner.accountLabel(configDir: NSHomeDirectory() + "/.claude"))
        XCTAssertNil(SessionScanner.accountLabel(configDir: NSHomeDirectory() + "/.claude/"))
    }

    func testReturnsOnlyRuleMatchedProcesses() {
        let rules = Rule.defaults() + [Rule(displayName: "Tests", pattern: ProcessInfo.processInfo.processName,
                                            kind: .whileProcessRuns, enabled: false)]
        let output = SessionScanner().run(rules: rules, now: Date())
        XCTAssertTrue(output.processes.contains { $0.pid == getpid() }, "a disabled rule's match is kept")
        XCTAssertTrue(output.processes.allSatisfy { p in rules.contains { $0.matches(p) } })
        XCTAssertLessThan(output.processes.count, ProcessScanner().snapshot(readingCPUOf: { _ in false }).count)
    }

    func testDescribesShellJobs() {
        XCTAssertEqual(SessionScanner.activityLabel([.init(shellPID: 1, label: "xcodebuild")]),
                       "xcodebuild running")
        XCTAssertEqual(SessionScanner.activityLabel([.init(shellPID: 1, label: nil)]),
                       "command running")
        XCTAssertEqual(SessionScanner.activityLabel([.init(shellPID: 1, label: "a"),
                                                     .init(shellPID: 2, label: "b")]),
                       "2 commands running")
    }
}

final class FolderLabelTests: XCTestCase {
    func label(_ folder: String) -> String {
        AgentSession(pid: 1, ppid: 0, ruleID: "r", processName: "claude", displayName: "Claude Code",
                     folder: folder, isWorking: false, startedAt: Date(), lastActive: Date()).folderLabel
    }

    func testCleansT3Folders() {
        XCTAssertEqual(label("/Users/me/.t3/worktrees/coloring/t3-f9dac1b0-b7e814c026d9e928"), "coloring (worktree)")
        XCTAssertEqual(label("/Users/me/.t3/scratch/2026-11-25-fix-login-redirect-0a1b2c3d"), "fix login redirect")
    }

    func testUsesProjectNameElsewhere() {
        XCTAssertEqual(label("/Users/me/Documents/projects/experiments/coloring"), "coloring")
        XCTAssertEqual(label(""), "")
    }
}

@MainActor
final class SessionDetailTests: XCTestCase {
    func testDetailDropsHostThenFolder() {
        var session = AgentSession(pid: 1, ppid: 0, ruleID: "agent.claude", processName: "claude",
                                   displayName: "Claude Code", folder: "/Users/me/dev/checkout-service",
                                   isWorking: true, startedAt: Date(), lastActive: Date())
        session.title = "Checkout retry logic"
        session.host = "T3 Code"
        session.account = "personal"
        session.activity = "xcodebuild running"
        XCTAssertEqual(PopoverView().sessionDetailVariants(session), [
            "xcodebuild running · T3 Code · personal · checkout-service",
            "xcodebuild running · personal · checkout-service",
            "xcodebuild running · personal",
        ])

        session.title = nil
        session.host = nil
        XCTAssertEqual(PopoverView().sessionDetailVariants(session), ["xcodebuild running · personal"])
    }
}


@MainActor
final class AppModelPreferenceTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite: String!
    private var clock = Date(timeIntervalSince1970: 1_700_000_000)
    private var battery: BatteryReading?

    override func setUp() async throws {
        suite = "BaristaPrefs.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
    }

    private let scanner = InstantScanner()
    private let notifier = RecordingNotifier()
    private var holdReads = 0

    private func makeModel() -> AppModel {
        AppModel(scanEngine: scanner, controller: NullController(), notifier: notifier, defaults: defaults,
                 now: { [unowned self] in self.clock }, readBattery: { [unowned self] in self.battery },
                 readOtherHolds: { [unowned self] in
                     self.holdReads += 1
                     return [OtherHold(pid: 7, process: "caffeinate", name: "test")]
                 },
                 startsAutomatically: false)
    }

    func testReadsOtherHoldsOnlyWhilePopoverShows() async {
        let model = makeModel()
        await scan(model, working: nil, after: 0)
        XCTAssertEqual(holdReads, 0)

        model.popoverVisible = true
        await model.otherHoldsTask?.value
        XCTAssertEqual(holdReads, 1, "read at once on open")
        XCTAssertEqual(model.otherHolds.map(\.process), ["caffeinate"])

        await scan(model, working: nil, after: 5)
        await model.otherHoldsTask?.value
        XCTAssertEqual(holdReads, 2, "read every scan while open")

        model.popoverVisible = false
        await scan(model, working: nil, after: 5)
        XCTAssertEqual(holdReads, 2)
        XCTAssertEqual(model.otherHolds.count, 1, "the last value is kept")
    }


    func testRuleSwitchesSurviveRelaunch() {
        makeModel().setRule(id: "agent.codex", enabled: false)
        let relaunched = makeModel()
        XCTAssertEqual(relaunched.rules.first { $0.id == "agent.codex" }?.enabled, false)
        XCTAssertEqual(relaunched.rules.first { $0.id == "agent.claude" }?.enabled, true)
    }

    func testHoldsDoNotSurviveRelaunch() {
        let model = makeModel()
        model.setScreenOn(true)
        model.pin(minutes: nil)
        let relaunched = makeModel()
        XCTAssertFalse(relaunched.keepScreenOn)
        XCTAssertNil(relaunched.pinnedUntil)
    }

    func testTimedPauseResumesOnItsOwn() {
        let model = makeModel()
        model.rest(minutes: 60)
        XCTAssertTrue(model.restNow)
        XCTAssertEqual(model.headline, "Paused for another 60 min. The Mac sleeps normally.")
        clock = clock.addingTimeInterval(59 * 60)
        model.tick()
        XCTAssertTrue(model.restNow)
        clock = clock.addingTimeInterval(61)
        model.tick()
        XCTAssertFalse(model.restNow)
        XCTAssertNil(model.pausedUntil)
    }

    private func scan(_ model: AppModel, working: Bool?, after seconds: TimeInterval) async {
        clock = clock.addingTimeInterval(seconds)
        if let working {
            let process = ScannedProcess(pid: 42, ppid: 1, name: "claude", cpuNanos: 0,
                                         startTime: clock, cwd: "/tmp/example-project")
            scanner.output = .init(processes: [process], workingPIDs: working ? [42] : [], lastActive: [42: clock])
        } else {
            scanner.output = .init()
        }
        model.tick()
        await model.scanTask?.value
    }

    func testUnchangedScanDoesNotPublish() async {
        let model = makeModel()
        await scan(model, working: nil, after: 0)
        var publishes = 0
        let watch = model.objectWillChange.sink { publishes += 1 }
        await scan(model, working: nil, after: 5)
        await scan(model, working: nil, after: 5)
        watch.cancel()
        XCTAssertEqual(publishes, 0)
    }

    func testWorkingSessionPublishesOnlyRealChanges() async {
        let model = makeModel()
        await scan(model, working: true, after: 0)
        let start = clock
        var publishes = 0
        let watch = model.objectWillChange.sink { publishes += 1 }
        // Same session, only lastActive moves.
        clock = clock.addingTimeInterval(5)
        let process = ScannedProcess(pid: 42, ppid: 1, name: "claude", cpuNanos: 0,
                                     startTime: start, cwd: "/tmp/example-project")
        scanner.output = .init(processes: [process], workingPIDs: [42], lastActive: [42: clock])
        model.tick()
        await model.scanTask?.value
        XCTAssertEqual(publishes, 0)

        scanner.output.workingPIDs = []
        model.tick()
        await model.scanTask?.value
        watch.cancel()
        XCTAssertGreaterThan(publishes, 0)
        XCTAssertEqual(model.sessions.first?.isWorking, false)
    }

    func testNotificationsAreOffUntilSwitchedOn() {
        XCTAssertFalse(makeModel().notifiesOnFinish)
    }

    func testNotifiesWhenALongTurnEnds() async {
        let model = makeModel()
        model.setNotifiesOnFinish(true)
        await scan(model, working: true, after: 0)
        await scan(model, working: true, after: 90)
        await scan(model, working: false, after: 5)
        XCTAssertEqual(notifier.finished, [42])
        await scan(model, working: false, after: 5)
        XCTAssertEqual(notifier.finished, [42], "one notification per turn")
    }

    func testQuietForShortTurnsExitsAndWhenOff() async {
        let model = makeModel()
        model.setNotifiesOnFinish(true)
        await scan(model, working: true, after: 0)
        await scan(model, working: false, after: 20)
        await scan(model, working: true, after: 5)
        await scan(model, working: nil, after: 120)
        XCTAssertEqual(notifier.finished, [])

        model.setNotifiesOnFinish(false)
        XCTAssertFalse(makeModel().notifiesOnFinish)
        await scan(model, working: true, after: 0)
        await scan(model, working: false, after: 120)
        XCTAssertEqual(notifier.finished, [])
    }

    func testLowBatteryReleasesHoldsUntilPluggedIn() {
        let model = makeModel()
        model.pin(minutes: nil)
        XCTAssertTrue(model.decision.systemHold)

        battery = BatteryReading(onBattery: true, percent: 19)
        model.tick()
        XCTAssertFalse(model.decision.systemHold)
        XCTAssertEqual(model.headline, "Battery at 19%. Barista lets the Mac sleep until you plug in.")

        battery = BatteryReading(onBattery: true, percent: 25)   // a reading above the line is not enough
        model.tick()
        XCTAssertFalse(model.decision.systemHold)

        battery = BatteryReading(onBattery: false, percent: 25)
        model.tick()
        XCTAssertTrue(model.decision.systemHold, "the pin comes back on power")
    }

    func testUntilResumePauseStays() {
        let model = makeModel()
        model.rest()
        clock = clock.addingTimeInterval(24 * 3600)
        model.tick()
        XCTAssertTrue(model.restNow)
        model.resume()
        XCTAssertFalse(model.restNow)
    }
}

private final class InstantScanner: SessionScanning {
    var output = SessionScanner.Output()
    func run(rules: [Rule], now: Date) -> SessionScanner.Output { output }
}

private final class RecordingNotifier: AgentNotifying {
    var finished: [pid_t] = []
    func agentFinished(_ session: AgentSession) { finished.append(session.pid) }
    func requestPermission(_ allowed: @escaping (Bool) -> Void) {}
    func sendTest(_ allowed: @escaping (Bool) -> Void) {}
}

private final class NullController: PowerControlling {
    var holdsSystem = false
    func apply(_ decision: PowerDecision) -> Bool {
        holdsSystem = decision.systemHold
        return true
    }
}

final class URLCommandTests: XCTestCase {
    private func parse(_ string: String) -> URLCommand? { URLCommand(URL(string: string)!) }

    func testParsesCommands() {
        XCTAssertEqual(parse("barista://hold?minutes=60"), .hold(minutes: 60))
        XCTAssertEqual(parse("barista://hold"), .hold(minutes: nil))
        XCTAssertEqual(parse("barista:hold"), .hold(minutes: nil))
        XCTAssertEqual(parse("BARISTA://Release"), .release)
        XCTAssertEqual(parse("barista://pause?minutes=30"), .pause(minutes: 30))
        XCTAssertEqual(parse("barista://pause"), .pause(minutes: nil))
        XCTAssertEqual(parse("barista://resume"), .resume)
        XCTAssertEqual(parse("barista://screen?on=1"), .screen(on: true))
        XCTAssertEqual(parse("barista://screen?on=off"), .screen(on: false))
        XCTAssertEqual(parse("barista://settings"), .settings)
        XCTAssertEqual(parse("barista://open"), .open)
        XCTAssertEqual(parse("barista://test-notification"), .testNotification)
    }

    func testRejectsBadInput() {
        XCTAssertNil(parse("barista://hold?minutes=soon"))
        XCTAssertNil(parse("barista://hold?minutes=0"))
        XCTAssertNil(parse("barista://screen"))
        XCTAssertNil(parse("barista://explode"))
        XCTAssertNil(parse("crema://hold"))
    }
}

final class GlyphTests: XCTestCase {
    func testParsesEveryCommandTheGlyphsUse() {
        let commands = SVGPath.commands("M1 2 H5 V6 L7 8 C1 2 3 4 5 6 Q9 9 10 10 Z")
        XCTAssertEqual(commands.count, 7)
        XCTAssertEqual(commands.first, .move(CGPoint(x: 1, y: 2)))
        XCTAssertEqual(commands[1], .line(CGPoint(x: 5, y: 2)))
        XCTAssertEqual(commands[2], .line(CGPoint(x: 5, y: 6)))
        XCTAssertEqual(commands.last, .close)
        XCTAssertEqual(SVGPath.commands("M1-2 L-3.5-4").last, .line(CGPoint(x: -3.5, y: -4)))
    }

    func testEveryGlyphFitsTheGrid() {
        for style in GlyphStyle.allCases {
            guard let shapes = style.shapes else { continue }
            for data in [shapes.body] + (shapes.holes.map { [$0] } ?? []) + shapes.solids + shapes.strokes {
                let bounds = SVGPath.bezier(data).bounds
                XCTAssertTrue(bounds.width > 0 || bounds.height > 0, "\(style) has an empty path")
                XCTAssertTrue(CGRect(x: 0, y: 0, width: 18, height: 18).contains(bounds), "\(style) leaves the 18 pt grid: \(bounds)")
            }
            for state in [GlyphState.idle, .active, .paused] {
                XCTAssertNotNil(GlyphRenderer.image(style, state))
            }
        }
        XCTAssertNil(GlyphRenderer.image(.classic, .active))
    }
}

@MainActor
final class GlyphPreferenceTests: XCTestCase {
    func testPickedGlyphSurvivesRelaunchAndDefaultsToDemitasse() {
        let suite = "BaristaGlyph.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        func make() -> AppModel {
            AppModel(scanEngine: SilentScanner(), controller: SilentController(), notifier: SilentNotifier(),
                     defaults: defaults, readBattery: { nil }, startsAutomatically: false)
        }
        XCTAssertEqual(make().glyphStyle, .demitasse)
        make().setGlyphStyle(.jug)
        XCTAssertEqual(make().glyphStyle, .jug)
    }
}

private final class SilentScanner: SessionScanning {
    func run(rules: [Rule], now: Date) -> SessionScanner.Output { .init() }
}
private final class SilentController: PowerControlling {
    var holdsSystem = false
    func apply(_ decision: PowerDecision) -> Bool { true }
}
private final class SilentNotifier: AgentNotifying {
    func agentFinished(_ session: AgentSession) {}
    func requestPermission(_ allowed: @escaping (Bool) -> Void) {}
    func sendTest(_ allowed: @escaping (Bool) -> Void) {}
}

@MainActor
final class SettingsWindowTests: XCTestCase {
    func testCommandWClosesTheSettingsWindow() {
        let window = SettingsWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100),
                                    styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.orderFront(nil)
        XCTAssertTrue(window.isVisible)
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                                     windowNumber: window.windowNumber, context: nil, characters: "w",
                                     charactersIgnoringModifiers: "w", isARepeat: false, keyCode: 13)!
        XCTAssertTrue(window.performKeyEquivalent(with: event))
        XCTAssertFalse(window.isVisible)
    }
}
