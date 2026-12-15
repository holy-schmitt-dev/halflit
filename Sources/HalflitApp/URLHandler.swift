import Foundation
import HalflitHooks
import os

/// Handles halflit:// links (docs/SPEC.md 6.7). Any web page or app can try to open one, so links are
/// rate limited, parsed by the pure HookURL parser (allow-listed verbs and parameters only), and limited
/// to the same low-harm commands as the CLI. Refused links are logged and do nothing. Halflit never
/// opens a callback URL, so status, next and doctor links only write their answer to the system log.
///
/// The app receives links once the bundled Info.plist declares the halflit URL type (CFBundleURLTypes),
/// a later manual step.
@MainActor final class URLHandler {
    /// At most this many links in `window` seconds; more are refused.
    static let limit = 10
    static let window: TimeInterval = 60

    private let now: () -> Date
    private let execute: (HookCommand) -> HookReply
    private var limiter = RateLimiter(limit: URLHandler.limit, window: URLHandler.window)
    private let log = Logger(subsystem: "com.holyschmittstudios.Halflit", category: "url")

    init(now: @escaping () -> Date, execute: @escaping (HookCommand) -> HookReply) {
        self.now = now
        self.execute = execute
    }

    @discardableResult
    func handle(_ url: URL) -> HookReply {
        guard limiter.allow(at: now()) else {
            log.notice("Refused a halflit:// link: rate limit")
            return .refused(.rateLimited)
        }
        do throws(HookError) {
            let command = try HookURL.parse(url.absoluteString)
            let reply = execute(command)
            log.info("Link \(command.verb.rawValue, privacy: .public): \(reply.text(for: command.verb), privacy: .public)")
            return reply
        } catch {
            log.notice("Refused a halflit:// link: \(error.description, privacy: .public)")
            return .refused(error)
        }
    }
}
