import Foundation
import SchedulerCore

// The don't-interrupt guard (docs/SPEC.md 6.6) reads on/off facts only: whether an app is fullscreen,
// which apps keep the display awake, which processes run by name, and whether a camera or microphone
// is in use. It never reads window contents, window titles or screen pixels, never opens a camera or
// microphone, records nothing and needs no permission prompt. Every read sits behind a protocol here
// so tests use fakes.

/// The guard signals that are on now. Tests use a fake.
@MainActor public protocol GuardSignals {
    func activeSignals() -> Set<GuardSignal>
}

/// Which signals are read and which apps count. Each signal can be turned off; a signal that is off
/// is not read at all.
public struct GuardSettings: Codable, Hashable, Sendable {
    public var enabled: Set<GuardSignal>
    /// Call apps, by bundle ID. A microphone in use counts only while one of these runs, because
    /// dictation and voice memos also use the microphone. Their display-sleep assertions count as presenting.
    public var callApps: Set<String>
    /// Presentation apps, by bundle ID, whose display-sleep assertions count as presenting.
    public var presentationApps: Set<String>
    /// Process names that mean the screen is being shared. There is no public "screen is shared" API,
    /// so this list is the user's escape hatch.
    public var sharingProcesses: Set<String>

    // UNVERIFIED ON HARDWARE: the bundle IDs and process names below (docs/spikes.md S2).
    public static let defaultCallApps: Set<String> = [
        "us.zoom.xos", "com.microsoft.teams2", "com.apple.FaceTime", "Cisco-Systems.Spark",
        "com.tinyspeck.slackmacgap", "com.hnc.Discord"
    ]
    public static let defaultPresentationApps: Set<String> = ["com.apple.iWork.Keynote", "com.microsoft.Powerpoint"]
    public static let defaultSharingProcesses: Set<String> = ["screensharingd", "CptHost"]

    public init(enabled: Set<GuardSignal> = Set(GuardSignal.allCases), callApps: Set<String> = defaultCallApps,
                presentationApps: Set<String> = defaultPresentationApps, sharingProcesses: Set<String> = defaultSharingProcesses) {
        self.enabled = enabled
        self.callApps = callApps
        self.presentationApps = presentationApps
        self.sharingProcesses = sharingProcesses
    }
}

/// Combines the per-signal probes according to `GuardSettings`.
@MainActor public final class SystemGuardSignals: GuardSignals {
    public var settings: GuardSettings
    let fullscreen: any FullscreenProbe
    let displaySleep: any DisplaySleepProbe
    let processes: any ProcessNameProbe
    let camera: any DeviceInUseProbe
    let microphone: any DeviceInUseProbe
    let apps: any AppEnvironment

    public init(settings: GuardSettings, fullscreen: any FullscreenProbe, displaySleep: any DisplaySleepProbe,
                processes: any ProcessNameProbe, camera: any DeviceInUseProbe, microphone: any DeviceInUseProbe,
                apps: any AppEnvironment) {
        self.settings = settings
        self.fullscreen = fullscreen
        self.displaySleep = displaySleep
        self.processes = processes
        self.camera = camera
        self.microphone = microphone
        self.apps = apps
    }

    public func activeSignals() -> Set<GuardSignal> {
        var on = Set<GuardSignal>()
        for signal in GuardSignal.allCases where settings.enabled.contains(signal) && isOn(signal) {
            on.insert(signal)
        }
        return on
    }

    private func isOn(_ signal: GuardSignal) -> Bool {
        switch signal {
        case .fullscreen:
            return fullscreen.isFullscreenAppOnActiveSpace()
        case .presenting:
            let counted = settings.presentationApps.union(settings.callApps)
            return !displaySleep.appsPreventingDisplaySleep().isDisjoint(with: counted)
        case .screenSharing:
            return !processes.runningProcessNames().isDisjoint(with: settings.sharingProcesses)
        case .camera:
            return camera.isInUse()
        case .microphone:
            return settings.callApps.contains(where: { apps.isRunning(bundleID: $0) }) && microphone.isInUse()
        }
    }
}
