import CoreAudio

/// Reads CoreAudio's "running somewhere" flag on each device that has input streams. A flag only: no
/// audio is read and no device is opened, so no Microphone permission is needed.
// UNVERIFIED ON HARDWARE: docs/spikes.md S2 (no prompt, no crash without a microphone usage description).
@MainActor public final class CoreAudioMicrophoneProbe: DeviceInUseProbe {
    public init() {}

    public func isInUse() -> Bool {
        inputDevices().contains { device in
            var address = Self.address(kAudioDevicePropertyDeviceIsRunningSomewhere)
            var running: UInt32 = 0
            var size = UInt32(MemoryLayout<UInt32>.size)
            let status = AudioObjectGetPropertyData(device, &address, 0, nil, &size, &running)
            return status == noErr && size == UInt32(MemoryLayout<UInt32>.size) && running != 0
        }
    }

    private func inputDevices() -> [AudioObjectID] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var address = Self.address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return [] }
        let count = Int(size) / MemoryLayout<AudioObjectID>.size
        guard count > 0, count <= 256 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size).filter { device in
            var streams = Self.address(kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeInput)
            var streamBytes: UInt32 = 0
            return AudioObjectGetPropertyDataSize(device, &streams, 0, nil, &streamBytes) == noErr && streamBytes > 0
        }
    }

    private static func address(_ selector: AudioObjectPropertySelector,
                                scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }
}
