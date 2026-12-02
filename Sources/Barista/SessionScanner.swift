import AppKit
import BaristaCore

protocol SessionScanning {
    func run(rules: [Rule], now: Date) -> SessionScanner.Output
}

/// Called serially off the main actor. Power controls are applied separately
/// so a slow scan cannot overwrite a newer user choice.
final class SessionScanner: SessionScanning {
    struct Details: Equatable {
        var title: String?
        var host: String?
        var hostBundlePath: String?
        var account: String?
        var activity: String?
    }

    struct Output {
        /// Only processes some rule matches, enabled or not; the rule engine
        /// needs nothing else.
        var processes: [ScannedProcess] = []
        var workingPIDs: Set<pid_t> = []
        var lastActive: [pid_t: Date] = [:]
        var details: [pid_t: Details] = [:]
    }

    private let scanner = ProcessScanner()
    private let detector = TurnDetector()
    private let shellJobs = ShellJobTracker()
    private let codexTranscripts = CodexTranscripts()

    /// argv and CLAUDE_CONFIG_DIR never change for a running process, so they
    /// are read once per (pid, start time).
    private struct CommandLine {
        var startTime: Date
        var arguments: [String]
        var configDir: String?
    }
    private var commandLines: [pid_t: CommandLine] = [:]

    /// Transcript titles, reread only when the transcript changes.
    private struct CachedTitle {
        var path: String
        var modified: Date
        var title: String?
    }
    private var transcriptTitles: [pid_t: CachedTitle] = [:]

    func run(rules: [Rule], now: Date) -> Output {
        let agentRules = rules.filter { $0.enabled && $0.kind == .whileAgentWorking }
        // Rules are matched once per process, here. A pid leaves agentPIDs
        // when it turns out to be a helper.
        var ruleMatched: Set<pid_t> = []
        var agentPIDs: Set<pid_t> = []
        func isAgentProcess(_ p: ScannedProcess) -> Bool { agentPIDs.contains(p.pid) }
        // CPU counters only for agent process trees: turn detection and shell
        // jobs need nothing else, and batch rules only need a process to exist.
        var processes = scanner.snapshot { p in
            guard rules.contains(where: { $0.matches(p) }) else { return false }
            ruleMatched.insert(p.pid)
            guard !p.isInAppBundle, !p.isAgentHelper, agentRules.contains(where: { $0.matches(p) }) else { return false }
            agentPIDs.insert(p.pid)
            return true
        }

        // Resolve argv, Claude's own session record and cwd only for the
        // agent processes that need them.
        var claudeSessions: [pid_t: ClaudeSessionInfo] = [:]
        var sessionIDs: [pid_t: String] = [:]
        var probes: [pid_t: SessionActivityProbe] = [:]
        var accounts: [pid_t: String] = [:]
        var liveCommandLines: [pid_t: CommandLine] = [:]
        var appServers: Set<pid_t> = []
        for index in processes.indices where isAgentProcess(processes[index]) {
            let process = processes[index]
            let commandLine = commandLines[process.pid].flatMap { $0.startTime == process.startTime ? $0 : nil }
                ?? Self.readCommandLine(process)
            // An empty read (the OS declined, or mid-exec) is retried next scan.
            if !commandLine.arguments.isEmpty { liveCommandLines[process.pid] = commandLine }
            let args = commandLine.arguments

            switch AgentPresets.preset(for: process)?.id {
            case "claude":
                let probe = SessionActivityProbe(claudeConfigDir: commandLine.configDir ?? Self.defaultClaudeConfigDir)
                let info = probe.claudeSession(pid: process.pid, processStart: process.startTime)
                // A session record means a real session, even in a process that
                // started as a pre-spawned background worker.
                if info == nil, Self.isClaudeHelper(args) {
                    processes[index].isAgentHelper = true
                    agentPIDs.remove(process.pid)
                    continue
                }
                probes[process.pid] = probe
                claudeSessions[process.pid] = info
                if let id = info?.sessionID ?? Self.claudeSessionID(args) { sessionIDs[process.pid] = id }
                if let configDir = commandLine.configDir { accounts[process.pid] = Self.accountLabel(configDir: configDir) }
            case "codex":
                // The daemon and Codex's sibling tools (codex-code-mode-host,
                // codex-exec-server) are not sessions.
                if Self.isCodexHelper(args) || Self.isCodexTool(process.name) {
                    processes[index].isAgentHelper = true
                    agentPIDs.remove(process.pid)
                    continue
                }
                if args.contains("app-server") { appServers.insert(process.pid) }
            default:
                break
            }
            processes[index].cwd = ProcessScanner.cwd(for: process.pid)
        }
        commandLines = liveCommandLines

        // A cwd shared by more than one live agent process cannot use the
        // directory-wide transcript signal, or an idle sibling would inherit a
        // busy sibling's writes.
        var cwdCounts: [String: Int] = [:]
        for p in processes where isAgentProcess(p) && !p.cwd.isEmpty {
            cwdCounts[p.cwd, default: 0] += 1
        }

        let jobs = shellJobs.update(agents: processes.filter { probes[$0.pid] != nil },
                                    processes: processes, now: now)

        // A Codex app server (as T3 Code runs it) hosts every thread in one
        // process from the home folder. It counts only while one of its
        // threads writes a transcript that no Codex CLI in that folder owns,
        // and takes that thread's folder.
        var appServerThreads: [(cwd: String, modified: Date)] = []
        if !appServers.isEmpty {
            let cliFolders = Set(processes.filter {
                isAgentProcess($0) && !appServers.contains($0.pid) && AgentPresets.preset(for: $0)?.id == "codex"
            }.map(\.cwd))
            appServerThreads = codexTranscripts
                .recentWrites(since: now.addingTimeInterval(-detector.config.fileActiveWindow), now: now)
                .filter { !cliFolders.contains($0.cwd) }
        }

        let working = detector.update(processes: processes, now: now) { proc in
            if appServers.contains(proc.pid) { return appServerThreads.first?.modified }
            if AgentPresets.preset(for: proc)?.id == "codex" {
                // Matched by folder, so only when no other agent shares it.
                guard isAgentProcess(proc), (cwdCounts[proc.cwd] ?? 0) == 1 else { return nil }
                return self.codexTranscripts.lastWrite(cwd: proc.cwd, now: now)
            }
            guard let probe = probes[proc.pid] else { return nil }
            let info = claudeSessions[proc.pid]
            // Claude's own record of its project path beats the kernel cwd,
            // which a `cd` in the session can move.
            let cwd = info?.cwd ?? proc.cwd
            let sessionTranscript = sessionIDs[proc.pid].map { id in { probe.lastClaudeWrite(cwd: cwd, sessionID: id) } }
            let directoryTranscript: (() -> Date?)? = (cwdCounts[proc.cwd] ?? 0) <= 1
                ? { probe.lastClaudeWrite(cwd: cwd) } : nil
            return ClaudeTurnSignal.lastActive(hasRunningJob: jobs[proc.pid] != nil,
                                               isBusy: info?.isBusy,
                                               sessionTranscript: sessionTranscript,
                                               directoryTranscript: directoryTranscript,
                                               now: now)
        }

        for index in processes.indices where appServers.contains(processes[index].pid) {
            if let thread = appServerThreads.first {
                processes[index].cwd = thread.cwd
            } else {
                processes[index].isAgentHelper = true   // no active thread: nothing to show
                agentPIDs.remove(processes[index].pid)
            }
        }

        var titles: [pid_t: String] = [:]
        var liveTitles: [pid_t: CachedTitle] = [:]
        for (pid, info) in claudeSessions {
            guard let probe = probes[pid] else { continue }
            if let title = transcriptTitle(pid: pid, info: info, probe: probe, cache: &liveTitles) {
                titles[pid] = title
            } else if let name = info.name {
                titles[pid] = name
            }
        }
        transcriptTitles = liveTitles

        var details: [pid_t: Details] = [:]
        let byPID = Dictionary(processes.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        for process in processes where isAgentProcess(process) {
            let info = claudeSessions[process.pid]
            let hostPath = Self.hostAppPath(of: process, in: byPID, ownerApp: { Self.owningApp(ofHelper: $0) })
            let threadCount = appServers.contains(process.pid) ? Set(appServerThreads.map(\.cwd)).count : 0
            let detail = Details(title: titles[process.pid] ?? (threadCount > 1 ? "\(threadCount) Codex threads" : nil),
                                 host: hostPath.map { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension } ?? info?.hostName,
                                 hostBundlePath: hostPath,
                                 account: accounts[process.pid],
                                 activity: jobs[process.pid].map(Self.activityLabel))
            if detail != Details() { details[process.pid] = detail }
        }

        let matched = processes.filter { ruleMatched.contains($0.pid) }
        return Output(
            processes: matched,
            workingPIDs: working,
            lastActive: Dictionary(uniqueKeysWithValues: matched.compactMap { process in
                detector.lastActive(for: process.pid).map { (process.pid, $0) }
            }),
            details: details
        )
    }

    /// The transcript's title for a session whose name Claude only derived
    /// from its folder ("brand-hub-bb"); nil when Claude has a real name or
    /// the transcript has no title yet.
    private func transcriptTitle(pid: pid_t, info: ClaudeSessionInfo, probe: SessionActivityProbe,
                                 cache: inout [pid_t: CachedTitle]) -> String? {
        guard info.name == nil || info.nameSource == "derived",
              let id = info.sessionID, let cwd = info.cwd,
              let path = probe.transcriptPath(cwd: cwd, sessionID: id),
              let modified = modificationDate(atPath: path) else { return nil }
        if let cached = transcriptTitles[pid], cached.path == path, cached.modified == modified {
            cache[pid] = cached
            return cached.title
        }
        let entry = CachedTitle(path: path, modified: modified,
                                title: SessionActivityProbe.transcriptTitle(atPath: path))
        cache[pid] = entry
        return entry.title
    }

    private static let defaultClaudeConfigDir = ("~/.claude" as NSString).expandingTildeInPath

    private static func readCommandLine(_ process: ScannedProcess) -> CommandLine {
        let (args, environment) = ProcessScanner.commandLine(for: process.pid,
                                                             environmentKeys: ["CLAUDE_CONFIG_DIR"])
        let configDir = environment["CLAUDE_CONFIG_DIR"].flatMap { $0.isEmpty ? nil : $0 }
        return CommandLine(startTime: process.startTime, arguments: args, configDir: configDir)
    }

    /// "personal" for ~/.claude-personal, the folder name for any other
    /// config dir, nil for the default one.
    static func accountLabel(configDir: String) -> String? {
        let standardized = (configDir as NSString).standardizingPath
        guard standardized != defaultClaudeConfigDir else { return nil }
        var name = (standardized as NSString).lastPathComponent
        for prefix in [".claude-", ".claude_", "."] where name.hasPrefix(prefix) && name.count > prefix.count {
            name.removeFirst(prefix.count)
            break
        }
        return name.isEmpty ? nil : name
    }

    /// "xcodebuild running", or a count when several jobs run.
    static func activityLabel(_ jobs: [ShellJobTracker.Job]) -> String {
        if jobs.count == 1 { return jobs[0].label.map { "\($0) running" } ?? "command running" }
        return "\(jobs.count) commands running"
    }

    /// The outermost GUI app above the process ("T3 Code", "Ghostty",
    /// "Visual Studio Code", not its nested helper app). Nil for daemons and
    /// unreadable chains.
    static func hostApp(of process: ScannedProcess, in byPID: [pid_t: ScannedProcess]) -> String? {
        hostAppPath(of: process, in: byPID).map { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension }
    }

    /// The outermost app bundle path above the process
    /// ("/Applications/T3 Code.app"), for bringing that app forward.
    ///
    /// An ancestor missing from the snapshot (root's /usr/bin/login, which
    /// Ghostty and Rex start shells through) is stepped over via `parentOf`.
    /// A background helper app (Rex's "Rex Server", launched by launchd) is
    /// swapped for the app it belongs to via `ownerApp`.
    static func hostAppPath(of process: ScannedProcess, in byPID: [pid_t: ScannedProcess],
                            parentOf: (pid_t) -> pid_t? = ProcessScanner.parentPID(of:),
                            ownerApp: (String) -> String? = { _ in nil }) -> String? {
        var pid = process.ppid
        for _ in 0..<32 where pid > 1 {
            guard let ancestor = byPID[pid] else {
                guard let parent = parentOf(pid) else { return nil }
                pid = parent
                continue
            }
            if let range = ancestor.path.range(of: ".app/") {
                let bundle = String(ancestor.path[..<range.lowerBound]) + ".app"
                return ownerApp(bundle) ?? bundle
            }
            pid = ancestor.ppid
        }
        return nil
    }

    /// For a background-only helper bundle, the running regular app whose
    /// bundle id prefixes the helper's ("com.superlogical.rex" for
    /// "com.superlogical.rex.server"). Nil for ordinary apps.
    static func owningApp(ofHelper bundlePath: String,
                          runningApps: () -> [(bundleID: String, path: String)] = runningRegularApps) -> String? {
        guard let info = Bundle(path: bundlePath)?.infoDictionary,
              let helperID = info["CFBundleIdentifier"] as? String else { return nil }
        let background = (info["LSUIElement"] as? Bool) == true || (info["LSUIElement"] as? String) == "1"
            || (info["LSBackgroundOnly"] as? Bool) == true || (info["LSBackgroundOnly"] as? String) == "1"
        guard background else { return nil }
        return runningApps()
            .filter { helperID.hasPrefix($0.bundleID + ".") }
            .max { $0.bundleID.count < $1.bundleID.count }?
            .path
    }

    private static func runningRegularApps() -> [(bundleID: String, path: String)] {
        NSWorkspace.shared.runningApplications.compactMap { app in
            guard app.activationPolicy == .regular, let id = app.bundleIdentifier,
                  let path = app.bundleURL?.path else { return nil }
            return (id, path)
        }
    }

    /// Claude's session id from `--session-id X`, `--resume X` or the `=` forms.
    static func claudeSessionID(_ args: [String]) -> String? {
        for (index, arg) in args.enumerated() {
            for flag in ["--session-id", "--resume"] {
                if arg.hasPrefix(flag + "=") { return String(arg.dropFirst(flag.count + 1)) }
                if arg == flag, index + 1 < args.count, !args[index + 1].hasPrefix("-") { return args[index + 1] }
            }
        }
        return nil
    }

    /// Tools Claude Code ships inside its own binary and runs under their own
    /// name (argv[0] "ugrep" for a search).
    private static let bundledToolNames: Set<String> = ["ugrep", "rg"]

    /// Processes that run Claude Code's binary but are not sessions: the
    /// background daemon ("claude daemon run"), its unclaimed "bg-pty-host" /
    /// "bg-spare" workers, and bundled tools. Only consulted when the process
    /// has no session record, so a claimed worker still counts.
    static func isClaudeHelper(_ args: [String]) -> Bool {
        guard let first = args.first else { return false }
        if bundledToolNames.contains((first as NSString).lastPathComponent) { return true }
        if args.dropFirst().first == "daemon" { return true }
        return args.contains { $0.hasPrefix("--bg-") }
    }

    /// The Codex app server's supervisor ("codex app-server daemon ...") sits
    /// beside the real server process and never does work itself.
    /// Codex ships helper binaries next to `codex` that run under their own
    /// name. npm installs name the CLI itself `codex-<arch>-apple-darwin`,
    /// which is a session.
    static func isCodexTool(_ name: String) -> Bool {
        let name = name.lowercased()
        return name.hasPrefix("codex-") && (name.hasSuffix("-host") || name.hasSuffix("-server"))
    }

    static func isCodexHelper(_ args: [String]) -> Bool {
        guard let index = args.firstIndex(of: "app-server") else { return false }
        return args.dropFirst(index + 1).first == "daemon"
    }
}
