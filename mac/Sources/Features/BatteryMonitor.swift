import Foundation
import IOKit.ps

public struct BatterySnapshot: Sendable, Equatable {
    public let level: Int
    public let isCharging: Bool
}

public enum BatteryMonitor {
    public static func currentMacBattery() -> BatterySnapshot {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else {
            return BatterySnapshot(level: 100, isCharging: true)
        }
        for source in list {
            if let desc = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any] {
                let current = desc[kIOPSCurrentCapacityKey as String] as? Int ?? 100
                let maxCap = desc[kIOPSMaxCapacityKey as String] as? Int ?? 100
                let pct = maxCap > 0 ? min(100, max(0, (current * 100) / maxCap)) : 100
                let state = desc[kIOPSPowerSourceStateKey as String] as? String
                let charging = (desc[kIOPSIsChargingKey as String] as? Bool ?? false) || (state == kIOPSACPowerValue)
                return BatterySnapshot(level: pct, isCharging: charging)
            }
        }
        return BatterySnapshot(level: 100, isCharging: true)
    }
}
