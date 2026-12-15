import XCTest
@testable import PlatformKit
@testable import SchedulerCore

/// Fakes for every guard probe, built fresh in each test.
@MainActor final class GuardRig {
    let probes = FakeGuardProbes()
    let camera = FakeDevice()
    let microphone = FakeDevice()
    let apps = FakeApps()

    func signals(_ settings: GuardSettings = GuardSettings()) -> SystemGuardSignals {
        SystemGuardSignals(settings: settings, fullscreen: probes, displaySleep: probes, processes: probes,
                           camera: camera, microphone: microphone, apps: apps)
    }
}

@MainActor final class GuardSignalsTests: XCTestCase {
    func testQuietMacHasNoSignals() {
        XCTAssertEqual(GuardRig().signals().activeSignals(), [])
    }

    func testEverySignalCanBeOn() {
        let rig = GuardRig()
        rig.probes.fullscreen = true
        rig.probes.displaySleepApps = ["com.apple.iWork.Keynote"]
        rig.probes.processNames = ["launchd", "screensharingd"]
        rig.camera.inUse = true
        rig.microphone.inUse = true
        rig.apps.running = ["us.zoom.xos"]
        XCTAssertEqual(rig.signals().activeSignals(), Set(GuardSignal.allCases))
    }

    func testATurnedOffSignalIsNeverRead() {
        let rig = GuardRig()
        rig.probes.fullscreen = true
        rig.camera.inUse = true
        rig.microphone.inUse = true
        rig.apps.running = ["us.zoom.xos"]
        let guardSignals = rig.signals(GuardSettings(enabled: [.presenting]))
        XCTAssertEqual(guardSignals.activeSignals(), [])
        XCTAssertEqual(rig.probes.reads, ["displaySleep"])
        XCTAssertEqual(rig.camera.reads, 0)
        XCTAssertEqual(rig.microphone.reads, 0)

        guardSignals.settings.enabled = []
        XCTAssertEqual(guardSignals.activeSignals(), [])
        XCTAssertEqual(rig.probes.reads, ["displaySleep"])
    }

    func testMicrophoneCountsOnlyDuringACall() {
        let rig = GuardRig()
        rig.microphone.inUse = true
        XCTAssertEqual(rig.signals().activeSignals(), [], "Dictation or a voice memo is not a call")
        rig.apps.running = ["com.apple.FaceTime"]
        XCTAssertEqual(rig.signals().activeSignals(), [.microphone])
        var settings = GuardSettings()
        settings.callApps = ["com.example.calls"]
        XCTAssertEqual(rig.signals(settings).activeSignals(), [], "The user's own list replaces the default")
        rig.apps.running = ["com.example.calls"]
        XCTAssertEqual(rig.signals(settings).activeSignals(), [.microphone])
    }

    func testCameraAloneCounts() {
        let rig = GuardRig()
        rig.camera.inUse = true
        XCTAssertEqual(rig.signals().activeSignals(), [.camera])
    }

    func testDisplaySleepCountsOnlyForPresentationAndCallApps() {
        let rig = GuardRig()
        rig.probes.displaySleepApps = ["com.apple.Safari", "com.apple.QuickTimePlayerX"]
        XCTAssertEqual(rig.signals().activeSignals(), [], "Watching a video is not presenting")
        rig.probes.displaySleepApps.insert("us.zoom.xos")
        XCTAssertEqual(rig.signals().activeSignals(), [.presenting])
        rig.probes.displaySleepApps = ["com.microsoft.Powerpoint"]
        XCTAssertEqual(rig.signals().activeSignals(), [.presenting])
    }

    func testScreenSharingUsesTheProcessList() {
        let rig = GuardRig()
        rig.probes.processNames = ["Finder", "Dock"]
        XCTAssertEqual(rig.signals().activeSignals(), [])
        rig.probes.processNames.insert("CptHost")
        XCTAssertEqual(rig.signals().activeSignals(), [.screenSharing])
        var settings = GuardSettings()
        settings.sharingProcesses = ["MySharer"]
        XCTAssertEqual(rig.signals(settings).activeSignals(), [])
    }

    // MARK: Pure helpers

    func testFullscreenHeuristic() {
        let main = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let side = CGRect(x: 1512, y: 0, width: 2560, height: 1440)
        func window(_ owner: String, pid: Int32 = 100, layer: Int = 0, _ bounds: CGRect) -> WindowSummary {
            WindowSummary(ownerPID: pid, ownerName: owner, layer: layer, bounds: bounds)
        }
        let h = FullscreenHeuristic.self
        XCTAssertTrue(h.hasFullscreenWindow([window("Keynote", main)], displays: [main, side], ownPID: 1))
        XCTAssertTrue(h.hasFullscreenWindow([window("Game", CGRect(x: 1512.2, y: 0, width: 2559.6, height: 1440))], displays: [main, side], ownPID: 1),
                      "Fractional bounds compare on whole pixels")
        XCTAssertFalse(h.hasFullscreenWindow([window("Safari", CGRect(x: 0, y: 33, width: 1512, height: 949))], displays: [main], ownPID: 1),
                       "A maximized window below the menu bar is not fullscreen")
        XCTAssertFalse(h.hasFullscreenWindow([window("Finder", main), window("Dock", main), window("Window Server", main)], displays: [main], ownPID: 1))
        XCTAssertFalse(h.hasFullscreenWindow([window("Halflit", pid: 1, main)], displays: [main], ownPID: 1))
        XCTAssertFalse(h.hasFullscreenWindow([window("Overlay", layer: 25, main)], displays: [main], ownPID: 1))
        XCTAssertFalse(h.hasFullscreenWindow([], displays: [main], ownPID: 1))
    }

    func testDisplaySleepAssertionParsing() {
        let pids = DisplaySleepAssertions.pids([
            10: ["PreventUserIdleSystemSleep"],
            20: ["PreventUserIdleDisplaySleep"],
            30: ["BackgroundTask", "NoDisplaySleepAssertion"],
            40: []
        ])
        XCTAssertEqual(pids, [20, 30])
    }

    // MARK: Privacy

    /// The guard must never read window contents, window titles or screen pixels, and never open a
    /// camera or microphone (PRIVACY.md). Scans the guard sources for the APIs that would.
    func testGuardNeverReadsContentsTitlesOrPixels() throws {
        let guardDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/PlatformKit/Guard")
        let files = try FileManager.default.contentsOfDirectory(at: guardDir, includingPropertiesForKeys: nil).filter { $0.pathExtension == "swift" }
        XCTAssertGreaterThanOrEqual(files.count, 6)
        let forbidden = ["kCGWindowName", "CGWindowListCreateImage", "CGDisplayCreateImage", "ScreenCaptureKit", "SCStream",
                         "SCShareableContent", "AVCapture", "AVAudio", "AudioDeviceStart", "AudioDeviceCreateIOProcID",
                         "CMIOStreamCopyBufferQueue", "AXUIElement", "proc_pidpath", "KERN_PROCARGS"]
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            for token in forbidden {
                XCTAssertFalse(text.contains(token), "\(file.lastPathComponent) uses \(token)")
            }
        }
    }
}
