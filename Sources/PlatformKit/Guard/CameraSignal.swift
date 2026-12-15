import CoreMediaIO

/// Whether any camera or any microphone is in use by some app. Tests use a fake.
@MainActor public protocol DeviceInUseProbe {
    func isInUse() -> Bool
}

/// Reads CoreMediaIO's "running somewhere" flag on each video device. A flag only: no frames are read
/// and no device is opened, so no Camera permission is needed.
// UNVERIFIED ON HARDWARE: docs/spikes.md S2 (no prompt, no crash without a camera usage description).
@MainActor public final class CoreMediaIOCameraProbe: DeviceInUseProbe {
    public init() {}

    public func isInUse() -> Bool {
        devices().contains { device in
            var address = Self.address(CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere))
            var running: UInt32 = 0
            var used: UInt32 = 0
            let status = CMIOObjectGetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &used, &running)
            return status == noErr && used == UInt32(MemoryLayout<UInt32>.size) && running != 0
        }
    }

    private func devices() -> [CMIOObjectID] {
        let system = CMIOObjectID(kCMIOObjectSystemObject)
        var address = Self.address(CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices))
        var size: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return [] }
        let count = Int(size) / MemoryLayout<CMIOObjectID>.size
        guard count > 0, count <= 64 else { return [] }
        var ids = [CMIOObjectID](repeating: 0, count: count)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(system, &address, 0, nil, size, &used, &ids) == noErr else { return [] }
        return Array(ids.prefix(Int(used) / MemoryLayout<CMIOObjectID>.size))
    }

    private static func address(_ selector: CMIOObjectPropertySelector) -> CMIOObjectPropertyAddress {
        CMIOObjectPropertyAddress(mSelector: selector,
                                  mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                                  mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
    }
}
