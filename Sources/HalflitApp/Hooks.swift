import Foundation
import HalflitHooks
import SchedulerCore

/// Carries out a validated hook command (from the CLI channel, a halflit:// link or an App Intent)
/// against the running app. The command set is fixed (HookCommand): apply one of the user's own
/// scenes, pause, resume, and read status. Nothing here writes a file of the caller's choosing, runs
/// a Shortcut by a name from the caller, or changes a kill switch or any other setting.
@MainActor final class HookExecutor {
    private let model: AppModel
    /// "Version 27.3 (Build 25D60)", for doctor.
    private let macOS: String

    init(model: AppModel, macOS: String) {
        self.model = model
        self.macOS = macOS
    }

    func run(_ command: HookCommand) -> HookReply {
        switch command {
        case .status, .next:
            let status = status()
            return HookReply(ok: true, message: status.next, status: status)
        case .doctor:
            return HookReply(ok: true, message: "Feature checks", doctor: doctor())
        case .resume:
            model.resume()
            return HookReply(ok: true, message: "Resumed. Halflit switches on schedule again.")
        case .pause(let request):
            guard model.pause(request.length) else {
                return HookReply(ok: false, message: "Nothing to pause: no switch is coming.")
            }
            return HookReply(ok: true, message: Self.pausedMessage(request))
        case .apply(let requested):
            let names = model.config.quickScenes.map(\.name)
            do throws(HookError) {
                let name = try HookInput.resolveScene(requested, among: names)
                guard let quick = model.config.quickScenes.first(where: { $0.name == name }) else {
                    return .refused(.unknownScene(HookInput.preview(requested)))
                }
                model.pick(quick)
                return HookReply(ok: true, message: "Applied \(name). It stays until the next switch.")
            } catch {
                return .refused(error)
            }
        }
    }

    static func pausedMessage(_ request: PauseRequest) -> String {
        switch request {
        case .untilNextSwitch: "Paused until the next switch."
        case .untilTomorrow: "Paused until midnight."
        case .minutes(let m) where m % 60 == 0: "Paused for \(m / 60) hour\(m == 60 ? "" : "s")."
        case .minutes(let m): "Paused for \(m) minute\(m == 1 ? "" : "s")."
        }
    }

    func status() -> HookStatus {
        let popover = model.status()
        let state = model.runner.lastStep?.state
        return HookStatus(appRunning: true, scene: popover.current, appearance: state?.scene.appearance?.rawValue,
                          paused: popover.isPaused, hold: popover.hold, next: popover.next, nextAt: state?.next?.at,
                          scenes: model.config.quickScenes.map(\.name))
    }

    /// The probe state of each private feature, without paths, names or location. Starts a fresh probe
    /// first; the helper answers later, so a feature can show "not checked yet" until doctor runs again.
    func doctor() -> DoctorReport {
        model.checkPrivateFeatures()
        let features = model.privateFeatures.map { FeatureCheck(key: $0.key, name: $0.name, state: Self.describe($0.state)) }
        var notes: [String] = []
        if model.privateFeatures.contains(where: { $0.state == .notChecked }) {
            notes.append("Some features were not checked yet. Run halflit doctor again in a moment.")
        }
        return DoctorReport(macOS: macOS, appRunning: true, features: features, notes: notes)
    }

    static func describe(_ state: PrivateFeatureStatus.State) -> String {
        switch state {
        case .notChecked: "not checked yet"
        case .available: "available"
        case .untested: "available, not yet tested on this macOS build"
        case .unavailable(let reason): "unavailable: \(reason)"
        case .degraded(let reason): "degraded: \(reason)"
        }
    }
}
