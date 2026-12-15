import CoreGraphics
import Foundation

// The seam between Halflit and the private frameworks. Everything is resolved at run time: dlopen from
// /System/Library/PrivateFrameworks, NSClassFromString, and a selector is only called after
// responds(to:) is true. No private framework is linked at build time and no private header is used.
// The call shapes below are our own minimal declarations, written from the selector names in
// docs/SPEC.md 2.2. Tests use a fake runtime, so they never load a framework or make a real call.

/// The only Objective-C method signatures the bridge knows how to call.
public enum PrivateCall {
    /// `- (BOOL)selector`
    case getBool
    /// `- (BOOL)selector:(BOOL)value`
    case setBool(Bool)
    /// `- (BOOL)selector:(float)value second:(BOOL)flag`
    case setFloatBool(Float, Bool)
    /// `- (BOOL)selector:(void *)out`. The runtime passes a zeroed buffer of this many bytes and returns its contents.
    case fill(byteCount: Int)
    /// `- (id)selector`
    case getObject
    /// `- (float)selector:(uint64_t)id`
    case floatForID(UInt64)
    /// `- (BOOL)selector:(id)value second:(id)key third:(uint64_t)id`
    case setProperty(NSNumber, String, UInt64)
}

public enum PrivateResult {
    case bool(Bool)
    case float(Float)
    case object(Any?)
    /// The method's BOOL result and the buffer it filled.
    case bytes(Bool, [UInt8])
}

/// An object of a private class.
public protocol PrivateReceiver {
    func responds(to selector: String) -> Bool
    /// Nil when the object does not respond to the selector. In that case nothing is called.
    func call(_ selector: String, _ call: PrivateCall) -> PrivateResult?
}

public protocol PrivateRuntime {
    /// The macOS version and build string.
    var osBuild: String { get }
    /// Loads a framework from /System/Library/PrivateFrameworks by name.
    func load(framework: String) -> Bool
    /// A new instance of a class found by name, or nil when the class is missing.
    func instance(of className: String) -> PrivateReceiver?
    func hasFunction(_ symbol: String, framework: String) -> Bool
    /// Calls `int symbol(uint32_t display, float *out)`. Nil when the symbol is missing.
    func getFloat(_ symbol: String, framework: String, display: UInt32) -> (status: Int32, value: Float)?
    /// Calls `int symbol(uint32_t display, float value)`. Nil when the symbol is missing.
    func setFloat(_ symbol: String, framework: String, display: UInt32, value: Float) -> Int32?
    /// The built-in display's ID (public CoreGraphics), or nil on a Mac without one.
    func builtInDisplayID() -> UInt32?
}

extension PrivateRuntime {
    /// A fresh client per call, after checking the framework, the class and every selector we may send it.
    func client(_ className: String, framework: String = "CoreBrightness", selectors: [String]) throws(Outcome) -> PrivateReceiver {
        guard load(framework: framework) else { throw .unavailable("\(framework) did not load") }
        guard let object = instance(of: className) else { throw .unavailable("\(className) is missing") }
        for selector in selectors where !object.responds(to: selector) {
            throw .unavailable("\(className) does not respond to \(selector)")
        }
        return object
    }
}

/// The real runtime. Only the helper process builds one.
public final class SystemRuntime: PrivateRuntime {
    private var handles: [String: UnsafeMutableRawPointer] = [:]

    public init() {}

    public var osBuild: String { ProcessInfo.processInfo.operatingSystemVersionString }

    private func handle(_ framework: String) -> UnsafeMutableRawPointer? {
        if let handle = handles[framework] { return handle }
        guard !framework.isEmpty, framework.allSatisfy({ $0.isASCII && $0.isLetter }) else { return nil }
        let path = "/System/Library/PrivateFrameworks/\(framework).framework/\(framework)"
        guard let handle = dlopen(path, RTLD_LAZY) else { return nil }
        handles[framework] = handle
        return handle
    }

    public func load(framework: String) -> Bool { handle(framework) != nil }

    public func instance(of className: String) -> PrivateReceiver? {
        guard let type = NSClassFromString(className) as? NSObject.Type else { return nil }
        return ObjectReceiver(target: type.init())
    }

    public func hasFunction(_ symbol: String, framework: String) -> Bool { function(symbol, framework) != nil }

    private func function(_ symbol: String, _ framework: String) -> UnsafeMutableRawPointer? {
        guard let handle = handle(framework) else { return nil }
        return dlsym(handle, symbol)
    }

    // UNVERIFIED ON HARDWARE
    public func getFloat(_ symbol: String, framework: String, display: UInt32) -> (status: Int32, value: Float)? {
        guard let function = function(symbol, framework) else { return nil }
        typealias Signature = @convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32
        var value: Float = .nan
        let status = unsafeBitCast(function, to: Signature.self)(display, &value)
        return (status, value)
    }

    // UNVERIFIED ON HARDWARE
    public func setFloat(_ symbol: String, framework: String, display: UInt32, value: Float) -> Int32? {
        guard let function = function(symbol, framework) else { return nil }
        typealias Signature = @convention(c) (UInt32, Float) -> Int32
        return unsafeBitCast(function, to: Signature.self)(display, value)
    }

    public func builtInDisplayID() -> UInt32? {
        var displays = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(UInt32(displays.count), &displays, &count) == .success else { return nil }
        return displays.prefix(Int(count)).first { CGDisplayIsBuiltin($0) != 0 }
    }
}

/// Sends messages to a private object through its method implementation, cast to one of the known shapes.
struct ObjectReceiver: PrivateReceiver {
    let target: NSObject

    func responds(to selector: String) -> Bool { target.responds(to: NSSelectorFromString(selector)) }

    // UNVERIFIED ON HARDWARE
    func call(_ selector: String, _ call: PrivateCall) -> PrivateResult? {
        let sel = NSSelectorFromString(selector)
        guard target.responds(to: sel), let imp = target.method(for: sel) else { return nil }
        switch call {
        case .getBool:
            typealias Signature = @convention(c) (AnyObject, Selector) -> Bool
            return .bool(unsafeBitCast(imp, to: Signature.self)(target, sel))
        case .setBool(let value):
            typealias Signature = @convention(c) (AnyObject, Selector, Bool) -> Bool
            return .bool(unsafeBitCast(imp, to: Signature.self)(target, sel, value))
        case .setFloatBool(let value, let flag):
            typealias Signature = @convention(c) (AnyObject, Selector, Float, Bool) -> Bool
            return .bool(unsafeBitCast(imp, to: Signature.self)(target, sel, value, flag))
        case .fill(let byteCount):
            typealias Signature = @convention(c) (AnyObject, Selector, UnsafeMutableRawPointer) -> Bool
            // Twice the size we read, zeroed, so a struct that grew in a new macOS cannot write past the end.
            let size = max(byteCount, 1) * 2
            let buffer = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 16)
            defer { buffer.deallocate() }
            buffer.initializeMemory(as: UInt8.self, repeating: 0, count: size)
            let ok = unsafeBitCast(imp, to: Signature.self)(target, sel, buffer)
            return .bytes(ok, Array(UnsafeRawBufferPointer(start: buffer, count: byteCount)))
        case .getObject:
            typealias Signature = @convention(c) (AnyObject, Selector) -> Unmanaged<AnyObject>?
            let result = unsafeBitCast(imp, to: Signature.self)(target, sel)
            // Cocoa naming rule: a "copy..." method hands back an object we own.
            return .object(selector.hasPrefix("copy") ? result?.takeRetainedValue() : result?.takeUnretainedValue())
        case .floatForID(let id):
            typealias Signature = @convention(c) (AnyObject, Selector, UInt64) -> Float
            return .float(unsafeBitCast(imp, to: Signature.self)(target, sel, id))
        case .setProperty(let value, let key, let id):
            typealias Signature = @convention(c) (AnyObject, Selector, AnyObject, AnyObject, UInt64) -> Bool
            return .bool(unsafeBitCast(imp, to: Signature.self)(target, sel, value, key as NSString, id))
        }
    }
}
