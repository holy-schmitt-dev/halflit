import Darwin

/// Names of running processes, used to spot known screen sharing helpers. Tests use a fake.
@MainActor public protocol ProcessNameProbe {
    func runningProcessNames() -> Set<String>
}

/// Lists process names with libproc. Only names are read: no arguments, environment or memory.
// UNVERIFIED ON HARDWARE: docs/spikes.md S2.
@MainActor public final class LibprocProcessNameProbe: ProcessNameProbe {
    public init() {}

    public func runningProcessNames() -> Set<String> {
        let estimate = proc_listallpids(nil, 0)
        guard estimate > 0, estimate < 100_000 else { return [] }
        // Room for processes started between the two calls.
        var pids = [pid_t](repeating: 0, count: Int(estimate) + 64)
        let count = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
        guard count > 0 else { return [] }
        var names = Set<String>()
        var buffer = [CChar](repeating: 0, count: 2 * Int(MAXCOMLEN) + 1)
        for pid in pids.prefix(min(Int(count), pids.count)) where pid > 0 {
            let length = buffer.withUnsafeMutableBytes { proc_name(pid, $0.baseAddress, UInt32($0.count)) }
            guard length > 0 else { continue }
            names.insert(String(decoding: buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self))
        }
        return names
    }
}
