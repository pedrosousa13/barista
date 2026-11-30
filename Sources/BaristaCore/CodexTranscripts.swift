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

    public init(root: String = ("~/.codex/sessions" as NSString).expandingTildeInPath, days: Int = 3) {
        self.root = root
        self.days = days
    }

    /// Newest transcript write for a Codex session running in `cwd`, or nil.
    public func lastWrite(cwd: String, now: Date = Date()) -> Date? {
        guard !cwd.isEmpty else { return nil }
        var newest: Date?
        var seen: Set<String> = []
        for dir in dayFolders(now: now) {
            guard let names = try? fileManager.contentsOfDirectory(atPath: dir) else { continue }
            for name in names where name.hasSuffix(".jsonl") {
                let path = dir + "/" + name
                seen.insert(path)
                guard folder(of: path) == cwd,
                      let modified = (try? fileManager.attributesOfItem(atPath: path))?[.modificationDate] as? Date
                else { continue }
                if newest.map({ modified > $0 }) ?? true { newest = modified }
            }
        }
        cwdByPath = cwdByPath.filter { seen.contains($0.key) }
        return newest
    }

    /// Every session transcript written at or after `since`, with its folder,
    /// newest first. Used for the Codex app server, which hosts many threads
    /// in one process and cannot be matched by its own folder.
    public func recentWrites(since: Date, now: Date = Date()) -> [(cwd: String, modified: Date)] {
        var writes: [(cwd: String, modified: Date)] = []
        for dir in dayFolders(now: now) {
            guard let names = try? fileManager.contentsOfDirectory(atPath: dir) else { continue }
            for name in names where name.hasSuffix(".jsonl") {
                let path = dir + "/" + name
                guard let modified = (try? fileManager.attributesOfItem(atPath: path))?[.modificationDate] as? Date,
                      modified >= since, let cwd = folder(of: path) else { continue }
                writes.append((cwd, modified))
            }
        }
        return writes.sorted { $0.modified > $1.modified }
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
        guard let cwd = Self.readCWD(path) else { return nil }   // retried next scan
        cwdByPath[path] = cwd
        return cwd
    }

    /// The `cwd` of the `session_meta` first line. Read as a bounded prefix,
    /// since that line also carries the full system prompt.
    static func readCWD(_ path: String) -> String? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 64 * 1024),
              let text = String(data: data, encoding: .utf8) ?? String(data: data.prefix(32 * 1024), encoding: .utf8),
              text.contains("\"session_meta\"") else { return nil }
        let line = text.prefix { $0 != "\n" }
        guard let key = line.range(of: "\"cwd\":\"") else { return nil }
        var value = ""
        var escaped = false
        for char in line[key.upperBound...] {
            if escaped {
                value.append(char == "n" ? "\n" : char == "t" ? "\t" : char)
                escaped = false
            } else if char == "\\" {
                escaped = true
            } else if char == "\"" {
                return value
            } else {
                value.append(char)
            }
        }
        return nil
    }
}
