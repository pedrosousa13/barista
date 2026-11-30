import Foundation
import IOKit.ps

/// The internal battery's state, or nil on a Mac without one.
public struct BatteryReading: Equatable {
    public var onBattery: Bool
    public var percent: Int

    public init(onBattery: Bool, percent: Int) {
        self.onBattery = onBattery
        self.percent = percent
    }

    public static func current() -> BatteryReading? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        let providing = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String?
        for source in list {
            guard let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let current = description[kIOPSCurrentCapacityKey] as? Int,
                  let max = description[kIOPSMaxCapacityKey] as? Int, max > 0 else { continue }
            return BatteryReading(onBattery: providing == kIOPMBatteryPowerKey,
                                  percent: current * 100 / max)
        }
        return nil
    }
}

/// Low once on battery at or under the threshold; clears only on power, so a
/// battery hovering at the threshold does not flip holds on and off.
public struct LowBatteryLatch: Equatable {
    public var threshold: Int
    public private(set) var isLow = false

    public init(threshold: Int = 20) {
        self.threshold = threshold
    }

    public mutating func update(_ reading: BatteryReading?) {
        guard let reading, reading.onBattery else {
            isLow = false
            return
        }
        if reading.percent <= threshold { isLow = true }
    }
}
