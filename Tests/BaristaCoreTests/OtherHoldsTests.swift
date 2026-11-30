import XCTest
@testable import BaristaCore

final class OtherHoldsTests: XCTestCase {
    func testKeepsUserHoldsAndDropsSystemNoise() {
        let names: [pid_t: String] = [10: "caffeinate", 11: "zsh", 12: "powerd", 13: "xcodebuild", 14: "barista", 15: "zoom.us"]
        let raw: [pid_t: [[String: Any]]] = [
            10: [["AssertType": "PreventUserIdleSystemSleep", "AssertName": "caffeinate command-line tool",
                  "AssertionOnBehalfOfPID": NSNumber(value: 11)]],
            12: [["AssertType": "PreventUserIdleSystemSleep", "AssertName": "Powerd - Prevent sleep while display is on"]],
            13: [["AssertType": "PreventUserIdleSystemSleep", "AssertName": "Xcode running tests."],
                 ["AssertType": "BackgroundTask", "AssertName": "bg"]],
            14: [["AssertType": "PreventUserIdleSystemSleep", "AssertName": "Claude Code"]],
            15: [["AssertType": "PreventUserIdleSystemSleep", "AssertName": "Zoom meeting"],
                 ["AssertType": "PreventUserIdleDisplaySleep", "AssertName": "Zoom meeting"]],
        ]
        let holds = OtherHolds.parse(raw, ownPID: 14) { names[$0] }
        XCTAssertEqual(holds, [
            OtherHold(pid: 10, process: "caffeinate", name: "caffeinate command-line tool", onBehalfOf: "zsh"),
            OtherHold(pid: 13, process: "xcodebuild", name: "Xcode running tests."),
            OtherHold(pid: 15, process: "zoom.us", name: "Zoom meeting", keepsDisplayOn: true),
        ])
    }

    func testReadsLiveAssertionsWithoutCrashing() {
        _ = OtherHolds.current()
    }
}
