import Foundation
import os
import PrivateBridge
import Security

// HalflitHelper: the XPC service that makes every private-framework call, so a crash in one of them
// cannot take down the app and its scheduler (docs/SPEC.md 2.4).
//
// Bundling is a later manual step. This executable has to be placed at
// Halflit.app/Contents/XPCServices/HalflitHelper.xpc/Contents/MacOS/HalflitHelper with an Info.plist
// (CFBundlePackageType XPC!, CFBundleIdentifier equal to helperServiceName) and signed with the app.
// Run on its own, outside a bundle, it exits: NSXPCListener.service() only works inside an XPC service.

/// The path of a running process's executable (public libproc call).
func executablePath(pid: pid_t) -> String? {
    var buffer = [UInt8](repeating: 0, count: 4096)
    let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
    guard length > 0 else { return nil }
    return String(decoding: buffer.prefix(Int(length)), as: UTF8.self)
}

/// The team ID this helper was signed with, or nil for an unsigned or ad-hoc build.
// UNVERIFIED ON HARDWARE (needs a signed build, spike S8)
func ownTeamID() -> String? {
    var code: SecCode?
    guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
    var staticCode: SecStaticCode?
    guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
    var info: CFDictionary?
    guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess else {
        return nil
    }
    return (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String
}

final class ListenerDelegate: NSObject, NSXPCListenerDelegate {
    private let service: HelperService
    private let requirement: String?

    init(service: HelperService, requirement: String?) {
        self.service = service
        self.requirement = requirement
    }

    /// Trust boundary: only our own app may connect.
    /// 1. The connecting process's executable must sit in Contents/MacOS of the app bundle this helper is
    ///    inside. This check goes by process ID, which is all an unsigned development build can offer.
    /// 2. Once the app is signed with a team ID, the code-signing requirement below becomes the strict
    ///    check: the system then refuses every message from a peer not signed by the same team.
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        guard let helper = Bundle.main.executablePath,
              let peer = executablePath(pid: connection.processIdentifier),
              HelperTrust.peerIsOurApp(peerExecutable: peer, helperExecutable: helper) else {
            return false
        }
        if let requirement { connection.setCodeSigningRequirement(requirement) }
        connection.exportedInterface = NSXPCInterface(with: HelperProtocol.self)
        connection.exportedObject = service
        connection.resume()
        return true
    }
}

// Logs the feature name and its outcome only.
let logger = Logger(subsystem: helperServiceName, category: "bridge")
let service = HelperService(bridge: PrivateBridge(runtime: SystemRuntime())) { line in
    logger.info("\(line, privacy: .public)")
}
let delegate = ListenerDelegate(service: service, requirement: HelperTrust.requirement(teamID: ownTeamID()))
let listener = NSXPCListener.service()
listener.delegate = delegate
listener.resume()
