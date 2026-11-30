import Foundation
import IOKit.pwr_mgt
import Darwin

/// A sleep hold another process owns: a hand-started `caffeinate`, a test
/// run in Xcode, a video call. Shown so "why is my Mac still awake" has an
/// answer; Barista never changes them.
public struct OtherHold: Equatable, Identifiable {
    public var id: String { "\(pid).\(name)" }
    public var pid: pid_t
    public var process: String
    public var name: String
    /// The process a helper holds for (caffeinate -w, or launched from a shell).
    public var onBehalfOf: String?
    public var keepsDisplayOn: Bool

    public init(pid: pid_t, process: String, name: String, onBehalfOf: String? = nil, keepsDisplayOn: Bool = false) {
        self.pid = pid
        self.process = process
        self.name = name
        self.onBehalfOf = onBehalfOf
        self.keepsDisplayOn = keepsDisplayOn
    }
}

public enum OtherHolds {
    static let systemTypes: Set<String> = ["PreventUserIdleSystemSleep", "PreventSystemSleep", "NoIdleSleepAssertion"]
    static let displayTypes: Set<String> = ["PreventUserIdleDisplaySleep", "NoDisplaySleepAssertion"]
    /// macOS's own bookkeeping holds, which every Mac shows and nobody can act on.
    static let systemProcesses: Set<String> = ["powerd", "WindowServer", "bluetoothd", "coreaudiod", "mds_stores", "sharingd"]

    /// Holds that keep the Mac or its display awake, excluding `ownPID` and
    /// macOS's own daemons. `raw` is IOPMCopyAssertionsByProcess's shape.
    public static func parse(_ raw: [pid_t: [[String: Any]]], ownPID: pid_t,
                             processName: (pid_t) -> String?) -> [OtherHold] {
        var holds: [OtherHold] = []
        for (pid, assertions) in raw where pid != ownPID {
            guard let process = processName(pid), !systemProcesses.contains(process) else { continue }
            for assertion in assertions {
                guard let type = assertion[kIOPMAssertionTypeKey] as? String,
                      systemTypes.contains(type) || displayTypes.contains(type) else { continue }
                let name = assertion[kIOPMAssertionNameKey] as? String ?? type
                let behalf = (assertion["AssertionOnBehalfOfPID"] as? NSNumber).map { pid_t($0.int32Value) }
                let hold = OtherHold(pid: pid, process: process, name: name,
                                     onBehalfOf: behalf.flatMap { $0 == pid ? nil : processName($0) },
                                     keepsDisplayOn: displayTypes.contains(type))
                if let index = holds.firstIndex(where: { $0.id == hold.id }) {
                    holds[index].keepsDisplayOn = holds[index].keepsDisplayOn || hold.keepsDisplayOn
                } else {
                    holds.append(hold)
                }
            }
        }
        return holds.sorted { ($0.process, $0.pid) < ($1.process, $1.pid) }
    }

    public static func current(ownPID: pid_t = getpid()) -> [OtherHold] {
        var unmanaged: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&unmanaged) == kIOReturnSuccess,
              let dictionary = unmanaged?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else { return [] }
        let raw = Dictionary(dictionary.map { (pid_t($0.key.int32Value), $0.value) }, uniquingKeysWith: { a, _ in a })
        return parse(raw, ownPID: ownPID, processName: processName)
    }

    static func processName(_ pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 256)
        guard proc_name(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return String(cString: buffer)
    }
}
