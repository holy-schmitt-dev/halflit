import AppKit
import IOKit.pwr_mgt

/// Bundle IDs of apps holding a display-sleep prevention assertion (presentations, calls). Tests use a fake.
@MainActor public protocol DisplaySleepProbe {
    func appsPreventingDisplaySleep() -> Set<String>
}

public enum DisplaySleepAssertions {
    /// Assertion types that keep the display awake (IOPMLib.h; CFSTR constants are not imported into Swift).
    public static let displaySleepTypes: Set<String> = ["PreventUserIdleDisplaySleep", "NoDisplaySleepAssertion"]

    /// Process IDs holding a display-sleep assertion, from assertion types by process ID.
    public static func pids(_ typesByPID: [Int32: [String]]) -> Set<Int32> {
        Set(typesByPID.filter { !displaySleepTypes.isDisjoint(with: $0.value) }.keys)
    }
}

/// Reads power assertions with IOPMCopyAssertionsByProcess, the same list `pmset -g assertions` shows.
/// Only each assertion's type is read, not its name or details.
// UNVERIFIED ON HARDWARE: docs/spikes.md S2.
@MainActor public final class PowerAssertionDisplaySleepProbe: DisplaySleepProbe {
    public init() {}

    public func appsPreventingDisplaySleep() -> Set<String> {
        var out: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&out) == kIOReturnSuccess, let byPID = out?.takeRetainedValue() as NSDictionary? else {
            return []
        }
        var typesByPID: [Int32: [String]] = [:]
        for (key, value) in byPID {
            guard let pid = (key as? NSNumber)?.int32Value, let assertions = value as? [NSDictionary] else { continue }
            typesByPID[pid] = assertions.compactMap { $0["AssertType"] as? String }
        }
        let own = ProcessInfo.processInfo.processIdentifier
        return Set(DisplaySleepAssertions.pids(typesByPID).filter { $0 != own }.compactMap {
            NSRunningApplication(processIdentifier: $0)?.bundleIdentifier
        })
    }
}
