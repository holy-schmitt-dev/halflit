import Foundation
@testable import PrivateBridge

/// A pretend Mac. Nothing here loads a framework or calls a real selector.
final class FakeRuntime: PrivateRuntime {
    var osBuild = "Version 27.3 (Build 27D100)"
    var frameworks: Set<String> = ["CoreBrightness", "DisplayServices"]
    var missingClasses: Set<String> = []
    var missingSelectors: Set<String> = []
    var missingFunctions: Set<String> = []
    var builtIn: UInt32? = 1

    // The pretend system state.
    var nightShiftOn = false
    var strength: Float = 0.5
    var fromHour: Int32 = 22
    var trueToneSupported = true
    var trueToneOn = true
    var brightness: Float = 0.8
    var keyboard: Float = 0.6
    var keyboardIDs: [NSNumber] = [7]

    // Faults.
    /// How many writes to accept and then drop without changing anything.
    var dropWrites = 0
    /// How many reads pass before an accepted write shows up (the daemon applies changes late).
    var lag = 0

    // What the code under test did.
    var loads: [String] = []
    var reads: [String] = []
    var writes: [String] = []
    /// Calls to a selector the object does not respond to. Must stay empty.
    var unguarded: [String] = []
    private var pending: [(readsLeft: Int, apply: () -> Void)] = []

    var touched: Bool { !(loads.isEmpty && reads.isEmpty && writes.isEmpty) }

    func load(framework: String) -> Bool {
        loads.append(framework)
        return frameworks.contains(framework)
    }

    func instance(of className: String) -> PrivateReceiver? {
        missingClasses.contains(className) ? nil : FakeReceiver(runtime: self, className: className)
    }

    func hasFunction(_ symbol: String, framework: String) -> Bool { !missingFunctions.contains(symbol) }

    func getFloat(_ symbol: String, framework: String, display: UInt32) -> (status: Int32, value: Float)? {
        guard hasFunction(symbol, framework: framework) else { return nil }
        didRead(symbol)
        return (0, brightness)
    }

    func setFloat(_ symbol: String, framework: String, display: UInt32, value: Float) -> Int32? {
        guard hasFunction(symbol, framework: framework) else { return nil }
        didWrite(symbol) { self.brightness = value }
        return 0
    }

    func builtInDisplayID() -> UInt32? { builtIn }

    func didRead(_ name: String) {
        reads.append(name)
        pending = pending.compactMap { item in
            if item.readsLeft <= 1 { item.apply(); return nil }
            return (item.readsLeft - 1, item.apply)
        }
    }

    func didWrite(_ name: String, _ apply: @escaping () -> Void) {
        writes.append(name)
        if dropWrites > 0 { dropWrites -= 1 } else if lag == 0 { apply() } else { pending.append((lag, apply)) }
    }

    var status: [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 40)
        bytes[1] = nightShiftOn ? 1 : 0
        withUnsafeBytes(of: fromHour.littleEndian) { bytes.replaceSubrange(8..<12, with: $0) }
        bytes[16] = 7
        bytes[32] = 1
        return bytes
    }
}

struct FakeReceiver: PrivateReceiver {
    let runtime: FakeRuntime
    let className: String

    func responds(to selector: String) -> Bool { !runtime.missingSelectors.contains(selector) }

    func call(_ selector: String, _ call: PrivateCall) -> PrivateResult? {
        guard responds(to: selector) else {
            runtime.unguarded.append(selector)
            return nil
        }
        switch (selector, call) {
        case ("getBlueLightStatus:", .fill(let count)):
            runtime.didRead(selector)
            return .bytes(true, Array(runtime.status.prefix(count)))
        case ("getStrength:", .fill):
            runtime.didRead(selector)
            return .bytes(true, withUnsafeBytes(of: runtime.strength.bitPattern.littleEndian) { Array($0) })
        case ("setStrength:commit:", .setFloatBool(let value, _)):
            runtime.didWrite(selector) { runtime.strength = value }
            return .bool(true)
        case ("setEnabled:", .setBool(let on)) where className == "CBBlueLightClient":
            runtime.didWrite(selector) { runtime.nightShiftOn = on }
            return .bool(true)
        case ("setEnabled:", .setBool(let on)):
            runtime.didWrite(selector) { runtime.trueToneOn = on }
            return .bool(true)
        case ("supported", .getBool):
            runtime.didRead(selector)
            return .bool(runtime.trueToneSupported)
        case ("available", .getBool):
            runtime.didRead(selector)
            return .bool(true)
        case ("enabled", .getBool):
            runtime.didRead(selector)
            return .bool(runtime.trueToneOn)
        case ("copyKeyboardBacklightIDs", .getObject):
            return .object(runtime.keyboardIDs)
        case ("brightnessForKeyboard:", .floatForID):
            runtime.didRead(selector)
            return .float(runtime.keyboard)
        case ("setProperty:withKey:keyboardID:", .setProperty(let value, let key, let id)):
            runtime.didWrite("\(selector) \(key) \(id)") { runtime.keyboard = value.floatValue }
            return .bool(true)
        default:
            runtime.unguarded.append("unexpected \(selector)")
            return nil
        }
    }
}

/// Holds a value a completion handler writes.
final class Box<Value>: @unchecked Sendable {
    var value: Value
    init(_ value: Value) { self.value = value }
}

/// What the fake helper connection should do, and what the client did to it.
final class Plan {
    /// Feature names whose calls stop the helper.
    var crashing: Set<String> = []
    var transports = 0
    var invalidated = 0
}

final class FakeTransport: HelperTransport {
    let plan: Plan
    let service: HelperService

    init(plan: Plan, service: HelperService) {
        self.plan = plan
        self.service = service
        plan.transports += 1
    }

    func proxy(onError: @escaping @Sendable (Error) -> Void) -> HelperProtocol? {
        FlakyHelper(plan: plan, service: service, onError: onError)
    }

    func invalidate() { plan.invalidated += 1 }
}

/// Forwards to a real HelperService over the fake runtime, or reports a broken connection.
final class FlakyHelper: NSObject, HelperProtocol {
    let plan: Plan
    let service: HelperService
    let onError: (Error) -> Void

    init(plan: Plan, service: HelperService, onError: @escaping (Error) -> Void) {
        self.plan = plan
        self.service = service
        self.onError = onError
    }

    private func crashes(_ feature: String) -> Bool {
        guard plan.crashing.contains(feature) else { return false }
        onError(CocoaError(.xpcConnectionInterrupted))
        return true
    }

    func configure(_ config: Data, reply: @escaping (Bool) -> Void) { service.configure(config, reply: reply) }

    func probe(feature: String, reply: @escaping (Data) -> Void) {
        if !crashes(feature) { service.probe(feature: feature, reply: reply) }
    }

    func set(feature: String, on: Bool, level: Double, reply: @escaping (Data) -> Void) {
        if !crashes(feature) { service.set(feature: feature, on: on, level: level, reply: reply) }
    }

    func restore(feature: String, reply: @escaping (Data) -> Void) {
        if !crashes(feature) { service.restore(feature: feature, reply: reply) }
    }
}
