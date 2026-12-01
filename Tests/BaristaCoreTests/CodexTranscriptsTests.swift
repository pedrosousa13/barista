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

    @discardableResult
    private func write(daysAgo: Int, name: String, cwd: String, modified: Date) throws -> String {
        let meta = #"{"timestamp":"t","type":"session_meta","payload":{"id":"x","cwd":"\#(cwd)","base_instructions":"long"}}"#
        return try write(daysAgo: daysAgo, name: name, contents: meta + "\n{\"type\":\"event\"}\n", modified: modified)
    }

    @discardableResult
    private func write(daysAgo: Int, name: String, contents: String, modified: Date) throws -> String {
        let day = Calendar.current.date(byAdding: .day, value: -daysAgo, to: now)!
        let c = Calendar.current.dateComponents([.year, .month, .day], from: day)
        let dir = String(format: "%@/%04d/%02d/%02d", root, c.year!, c.month!, c.day!)
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let path = dir + "/" + name
        try contents.write(toFile: path, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: path)
        return path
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

    func testReadsFirstLineOutcomes() throws {
        let partial = try write(daysAgo: 0, name: "a.jsonl", contents: #"{"type":"session_meta","payload":{"cw"#, modified: now)
        XCTAssertEqual(CodexTranscripts.readCWD(partial), .incomplete)
        let other = try write(daysAgo: 0, name: "b.jsonl", contents: "{\"type\":\"event\"}\n", modified: now)
        XCTAssertEqual(CodexTranscripts.readCWD(other), .noFolder)
        let long = try write(daysAgo: 0, name: "c.jsonl", contents: String(repeating: "x", count: 70_000), modified: now)
        XCTAssertEqual(CodexTranscripts.readCWD(long), .noFolder, "a full read with no newline is final")
        let cut = try write(daysAgo: 0, name: "d.jsonl", contents: #"{"type":"session_meta","payload":{"cwd":"/p/app"}}"# + "\n{\"a\":\"é\"}", modified: now)
        let handle = try XCTUnwrap(FileHandle(forWritingAtPath: cut))
        try handle.truncate(atOffset: try handle.seekToEnd() - 3)   // "é" loses its second byte
        try handle.close()
        XCTAssertEqual(CodexTranscripts.readCWD(cut), .found("/p/app"), "a later line cut mid-character is ignored")
    }

    func testRetriesAFirstLineStillBeingWritten() throws {
        let transcripts = CodexTranscripts(root: root)
        try write(daysAgo: 0, name: "rollout-a.jsonl", contents: #"{"type":"session_meta","payload":{"cw"#, modified: now)
        XCTAssertNil(transcripts.lastWrite(cwd: "/p/app", now: now))
        try write(daysAgo: 0, name: "rollout-a.jsonl", cwd: "/p/app", modified: now)
        XCTAssertEqual(transcripts.lastWrite(cwd: "/p/app", now: now.addingTimeInterval(5)), now)
    }

    func testDoesNotRereadACompleteFirstLineWithNoFolder() throws {
        let transcripts = CodexTranscripts(root: root)
        try write(daysAgo: 0, name: "rollout-a.jsonl", contents: "{\"type\":\"event\"}\n", modified: now)
        XCTAssertNil(transcripts.lastWrite(cwd: "/p/app", now: now))
        try write(daysAgo: 0, name: "rollout-a.jsonl", cwd: "/p/app", modified: now)
        XCTAssertNil(transcripts.lastWrite(cwd: "/p/app", now: now.addingTimeInterval(5)))
    }

    func testListsFoldersOncePerScan() throws {
        let transcripts = CodexTranscripts(root: root)
        try write(daysAgo: 0, name: "rollout-a.jsonl", cwd: "/p/one", modified: now)
        XCTAssertEqual(transcripts.lastWrite(cwd: "/p/one", now: now), now)
        try write(daysAgo: 0, name: "rollout-b.jsonl", cwd: "/p/two", modified: now)
        XCTAssertNil(transcripts.lastWrite(cwd: "/p/two", now: now), "same scan, same listing")
        XCTAssertEqual(transcripts.lastWrite(cwd: "/p/two", now: now.addingTimeInterval(5)), now)
    }

    func testRecentWritesForgetsRemovedFiles() throws {
        let transcripts = CodexTranscripts(root: root)
        let path = try write(daysAgo: 0, name: "rollout-a.jsonl", cwd: "/p/one", modified: now)
        XCTAssertEqual(transcripts.recentWrites(since: now.addingTimeInterval(-60), now: now).map(\.cwd), ["/p/one"])
        try FileManager.default.removeItem(atPath: path)
        XCTAssertTrue(transcripts.recentWrites(since: now.addingTimeInterval(-60), now: now.addingTimeInterval(5)).isEmpty)
        try write(daysAgo: 0, name: "rollout-a.jsonl", cwd: "/p/two", modified: now)
        XCTAssertEqual(transcripts.recentWrites(since: now.addingTimeInterval(-60), now: now.addingTimeInterval(10)).map(\.cwd),
                       ["/p/two"], "the old folder was pruned, so the file is read again")
    }
}
