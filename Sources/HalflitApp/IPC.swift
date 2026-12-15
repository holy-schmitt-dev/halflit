import Foundation
import HalflitHooks
import os

/// Answers the halflit CLI over distributed notifications (IPCChannel). Any process in the login
/// session can post a request, so each one is rate limited and validated with the same pure parser
/// as the CLI and the URL scheme before anything runs. A request without a valid id is dropped
/// unanswered; any other refusal is answered with the reason.
@MainActor final class IPCServer {
    /// At most this many requests in `window` seconds; more are refused.
    static let limit = 30
    static let window: TimeInterval = 10

    private let center: any HookNotifying
    private let now: () -> Date
    private let execute: (HookCommand) -> HookReply
    private var limiter = RateLimiter(limit: IPCServer.limit, window: IPCServer.window)
    private let log = Logger(subsystem: "com.holyschmittstudios.Halflit", category: "cli")

    init(center: any HookNotifying, now: @escaping () -> Date, execute: @escaping (HookCommand) -> HookReply) {
        self.center = center
        self.now = now
        self.execute = execute
    }

    func start() {
        center.observe(IPCChannel.request) { [weak self] info in self?.handle(info) }
    }

    func handle(_ info: [String: String]?) {
        guard let id = IPCRequest.id(in: info) else {
            log.notice("Dropped a request without a valid id")
            return
        }
        let reply: HookReply
        if !limiter.allow(at: now()) {
            log.notice("Refused a request: rate limit")
            reply = .refused(.rateLimited)
        } else {
            do throws(HookError) {
                let request = try IPCRequest.decode(info)
                reply = execute(request.command)
                log.info("CLI \(request.command.verb.rawValue, privacy: .public): \(reply.ok ? "done" : "refused", privacy: .public)")
            } catch {
                log.notice("Refused a request: \(error.description, privacy: .public)")
                reply = .refused(error)
            }
        }
        center.post(IPCChannel.reply, userInfo: IPCReply.userInfo(id: id, reply: reply))
    }
}
