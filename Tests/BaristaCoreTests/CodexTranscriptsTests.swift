import XCTest
@testable import BaristaCore

final class CodexTranscriptsTests: XCTestCase {
    private var root: String!
    private let now = Date(timeIntervalSince1970: 1_795_000_000)

    override func setUp() {
        root = NSTemporaryDirectory() + "barista-codex-\(UUID().uuidString)"
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: root)
    }

    private func write(daysAgo: Int, name: String, cwd: String, modified: Date) throws {
        let day = Calendar.current.date(byAdding: .day, value: -daysAgo, to: now)!
        let c = Calendar.current.dateComponents([.year, .month, .day], from: day)
        let dir = String(format: "%@/%04d/%02d/%02d", root, c.year!, c.month!, c.day!)
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let path = dir + "/" + name
        let meta = #"{"timestamp":"t","type":"session_meta","payload":{"id":"x","cwd":"\#(cwd)","base_instructions":"long"}}"#
        try (meta + "\n{\"type\":\"event\"}\n").write(toFile: path, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: path)
    }

    func testNewestWriteInTheSessionFolder() throws {
        try write(daysAgo: 0, name: "rollout-a.jsonl", cwd: "/p/app", modified: now.addingTimeInterval(-30))
        try write(daysAgo: 1, name: "rollout-b.jsonl", cwd: "/p/app", modified: now.addingTimeInterval(-10))
        try write(daysAgo: 0, name: "rollout-c.jsonl", cwd: "/p/other", modified: now)
        let transcripts = CodexTranscripts(root: root)
        XCTAssertEqual(transcripts.lastWrite(cwd: "/p/app", now: now), now.addingTimeInterval(-10))
        XCTAssertNil(transcripts.lastWrite(cwd: "/p/missing", now: now))
    }

    func testIgnoresFoldersOlderThanTheWindow() throws {
        try write(daysAgo: 5, name: "rollout-old.jsonl", cwd: "/p/app", modified: now)
        XCTAssertNil(CodexTranscripts(root: root).lastWrite(cwd: "/p/app", now: now))
    }

    func testReadsEscapedFolder() throws {
        try write(daysAgo: 0, name: "rollout-q.jsonl", cwd: #"/p/my \"app\""#, modified: now)
        XCTAssertEqual(CodexTranscripts(root: root).lastWrite(cwd: #"/p/my "app""#, now: now), now)
    }

    func testRecentWritesAcrossFoldersNewestFirst() throws {
        try write(daysAgo: 0, name: "rollout-a.jsonl", cwd: "/p/one", modified: now.addingTimeInterval(-30))
        try write(daysAgo: 0, name: "rollout-b.jsonl", cwd: "/p/two", modified: now.addingTimeInterval(-5))
        try write(daysAgo: 1, name: "rollout-c.jsonl", cwd: "/p/old", modified: now.addingTimeInterval(-900))
        let writes = CodexTranscripts(root: root).recentWrites(since: now.addingTimeInterval(-150), now: now)
        XCTAssertEqual(writes.map(\.cwd), ["/p/two", "/p/one"])
    }
}
