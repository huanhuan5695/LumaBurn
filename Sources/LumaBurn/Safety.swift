import Foundation
import IOKit.ps
import IOKit

enum Safety {
    static func powerWarning(percent: Int, onBattery: Bool) -> String? {
        guard onBattery, (0...20).contains(percent) else { return nil }
        return "电量仅剩 \(percent)%，请接通电源，避免写入中断。"
    }

    static func batteryWarning() -> String? {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in sources {
            guard let info = IOPSGetPowerSourceDescription(snapshot, source)?.takeUnretainedValue() as? [String: Any],
                  info[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let charge = info[kIOPSCurrentCapacityKey] as? Int,
                  let limit = info[kIOPSMaxCapacityKey] as? Int, limit > 0 else { continue }
            return powerWarning(percent: charge * 100 / limit, onBattery: info[kIOPSPowerSourceStateKey] as? String == kIOPSBatteryPowerValue)
        }
        return nil
    }

    // Registry entry IDs change even when a newly inserted disc reuses the BSD name.
    static func mediaID(_ node: String?) -> UInt64? {
        guard let node, let query = IOBSDNameMatching(kIOMainPortDefault, 0, node) else { return nil }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, query)
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var id: UInt64 = 0
        return IORegistryEntryGetRegistryEntryID(service, &id) == KERN_SUCCESS ? id : nil
    }
}

struct JobClock {
    private var start: TimeInterval = 0
    private var lastChange: TimeInterval = 0
    private var previous = -1.0
    private var phase = ""
    var warning: String?
    var estimate: String?
    mutating func reset(at now: TimeInterval) {
        self = Self()
        start = now
        lastChange = now
    }
    mutating func tick(at now: TimeInterval, phase: String, fraction: Double, writing: Bool) {
        if self.phase != phase || previous != fraction {
            self.phase = phase
            previous = fraction
            lastChange = now
        }
        warning = now - lastChange >= 90 ? "已超过 90 秒没有新进度。请保持供电和连接，等待设备响应。" : nil
        estimate = nil
        let elapsed = now - start
        guard writing, warning == nil, elapsed >= 5, fraction >= 0.01, fraction < 1 else { return }
        estimate = timecode(elapsed * (1 - fraction) / fraction, roundUp: true)
    }
}
