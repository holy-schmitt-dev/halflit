import Foundation

/// Posts and observes the hook notifications. The app and the CLI use `DistributedHookCenter`;
/// tests use a fake.
@MainActor public protocol HookNotifying: AnyObject {
    /// Calls `handler` with the string user info of each `name` notification (nil when it is not all strings).
    func observe(_ name: String, _ handler: @escaping @MainActor @Sendable ([String: String]?) -> Void)
    func post(_ name: String, userInfo: [String: String])
}

/// macOS distributed notifications, which the system delivers between processes in this login
/// session only. Nothing listens on a socket or the network. Posts use deliverImmediately, so an
/// accessory app that is not frontmost still gets them at once. Observers last as long as the process.
@MainActor public final class DistributedHookCenter: HookNotifying {
    private let center = DistributedNotificationCenter.default()
    private var tokens: [any NSObjectProtocol] = []

    public init() {}

    public func observe(_ name: String, _ handler: @escaping @MainActor @Sendable ([String: String]?) -> Void) {
        let token = center.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { note in
            let info = IPCChannel.strings(note.userInfo)
            MainActor.assumeIsolated { handler(info) }
        }
        tokens.append(token)
    }

    public func post(_ name: String, userInfo: [String: String]) {
        center.postNotificationName(Notification.Name(name), object: nil, userInfo: userInfo, deliverImmediately: true)
    }
}
