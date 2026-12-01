import Foundation

/// Codex CLI's turn signal: the write time of its rollout transcript.
/// Codex writes `~/.codex/sessions/YYYY/MM/DD/rollout-*.jsonl`, whose first
/// line is a `session_meta` record carrying the session's `cwd`. A session is
/// matched to its transcript by that folder, so this only applies when one
/// Codex process runs in the folder (the caller checks).
///
/// Only the last few days of folders are read. A resumed session older than
/// that falls back to the CPU signal.
public final class CodexTranscripts {
    private let root: String
    private let days: Int
    private let fileManager = FileManager.default
    /// A transcript's folder never changes, so each file's first line is read once.
    private var cwdByPath: [String: String] = [:]
    /// Files whose complete first line names no folder. Not read again.
    private var noCWD: Set<String> = []
    /// The day folders' transcripts, listed once per scan time.
    private var listing: (now: Date, paths: [String])?

    public init(root: String = ("~/.codex/sessions" as NSString).expandingTildeInPath, days: Int = 3) {
        self.root = root
        self.days = days
    }

    /// Newest transcript write for a Codex session running in `cwd`, or nil.
    public func lastWrite(cwd: String, now: Date = Date()) -> Date? {
        guard !cwd.isEmpty else { return nil }
        var newest: Date?
        for path in transcripts(now: now) {
            guard folder(of: path) == cwd, let modified = modificationDate(atPath: path) else { continue }
            if newest.map({ modified > $0 }) ?? true { newest = modified }
        }
        return newest
    }

    /// Every session transcript written at or after `since`, with its folder,
    /// newest first. Used for the Codex app server, which hosts many threads
    /// in one process and cannot be matched by its own folder.
    public func recentWrites(since: Date, now: Date = Date()) -> [(cwd: String, modified: Date)] {
        var writes: [(cwd: String, modified: Date)] = []
        for path in transcripts(now: now) {
            guard let modified = modificationDate(atPath: path), modified >= since,
                  let cwd = folder(of: path) else { continue }
            writes.append((cwd, modified))
        }
        return writes.sorted { $0.modified > $1.modified }
    }

    /// Every transcript in the day folders. Listed once for all Codex
    /// processes in a scan (calls with the same `now`); a new listing drops
    /// cached folders of files that left the window.
    private func transcripts(now: Date) -> [String] {
        if let listing, listing.now == now { return listing.paths }
        var paths: [String] = []
        for dir in dayFolders(now: now) {
            guard let names = try? fileManager.contentsOfDirectory(atPath: dir) else { continue }
            paths += names.filter { $0.hasSuffix(".jsonl") }.map { dir + "/" + $0 }
        }
        let listed = Set(paths)
        cwdByPath = cwdByPath.filter { listed.contains($0.key) }
        noCWD = noCWD.filter { listed.contains($0) }
        listing = (now, paths)
        return paths
    }

    private func dayFolders(now: Date) -> [String] {
        let calendar = Calendar.current
        return (0..<days).compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: -offset, to: now) else { return nil }
            let parts = calendar.dateComponents([.year, .month, .day], from: day)
            guard let y = parts.year, let m = parts.month, let d = parts.day else { return nil }
            return String(format: "%@/%04d/%02d/%02d", root, y, m, d)
        }
    }

    private func folder(of path: String) -> String? {
        if let cached = cwdByPath[path] { return cached }
        guard !noCWD.contains(path) else { return nil }
        switch Self.readCWD(path) {
        case .found(let cwd): cwdByPath[path] = cwd; return cwd
        case .noFolder: noCWD.insert(path); return nil
        case .incomplete: return nil   // still being written: retried next scan
        }
    }

    enum FirstLine: Equatable {
        case found(String)
        /// The first line is complete, or the read hit its bound, and names no folder.
        case noFolder
        /// A short first line with no newline yet.
        case incomplete
    }

    /// The `cwd` of the `session_meta` first line. Read as a bounded prefix,
    /// since that line also carries the full system prompt.
    static func readCWD(_ path: String) -> FirstLine {
        let limit = 64 * 1024
        guard let handle = FileHandle(forReadingAtPath: path) else { return .incomplete }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: limit) else { return .incomplete }
        let newline = data.firstIndex(of: UInt8(ascii: "\n"))
        let miss: FirstLine = newline != nil || data.count >= limit ? .noFolder : .incomplete
        // Decode the first line only, so a later line cut mid-character
        // cannot fail the read.
        let bytes = data[..<(newline ?? data.endIndex)]
        guard let line = String(data: bytes, encoding: .utf8) ?? String(data: bytes.prefix(32 * 1024), encoding: .utf8),
              line.contains("\"session_meta\"") else { return miss }
        guard let key = line.range(of: "\"cwd\":\"") else { return miss }
        var value = ""
        var escaped = false
        for char in line[key.upperBound...] {
            if escaped {
                value.append(char == "n" ? "\n" : char == "t" ? "\t" : char)
                escaped = false
            } else if char == "\\" {
                escaped = true
            } else if char == "\"" {
                return .found(value)
            } else {
                value.append(char)
            }
        }
        return miss
    }
}
