import AppIntents
import HalflitHooks

// App Intents for Shortcuts (docs/SPEC.md 6.7): Apply Scene, Pause, Resume and Get Status. They run in
// the app process through the same HookExecutor and validation as the CLI and the URL scheme.
//
// Intent discovery needs the bundled app: Shortcuts finds intents through the App Intents metadata that
// Xcode's build extracts into Halflit.app. `swift build` compiles these types, but Shortcuts lists them
// only once the app is bundled, a later manual step.

/// The app's executor, set by the app delegate at launch.
@MainActor enum IntentHooks {
    static var executor: HookExecutor?

    static func run(verb: HookCommand.Verb, argument: String? = nil) throws -> HookReply {
        let command: HookCommand
        do throws(HookError) {
            command = try HookCommand.make(verb: verb.rawValue, argument: argument)
        } catch {
            throw IntentFailure(message: error.description)
        }
        guard let executor else { throw IntentFailure(message: HookError.appNotRunning.description) }
        let reply = executor.run(command)
        guard reply.ok else { throw IntentFailure(message: reply.message) }
        return reply
    }
}

struct IntentFailure: Error, CustomLocalizedStringResourceConvertible {
    let message: String
    var localizedStringResource: LocalizedStringResource { LocalizedStringResource(stringLiteral: message) }
}

struct ApplySceneIntent: AppIntent {
    static let title: LocalizedStringResource = "Apply Scene"

    @Parameter(title: "Scene")
    var scene: String

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let reply = try IntentHooks.run(verb: .apply, argument: scene)
        return .result(dialog: IntentDialog(stringLiteral: reply.message))
    }
}

struct PauseScheduleIntent: AppIntent {
    static let title: LocalizedStringResource = "Pause Schedule"

    /// Empty pauses until the next switch.
    @Parameter(title: "Minutes")
    var minutes: Int?

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let reply = try IntentHooks.run(verb: .pause, argument: minutes.map { "\($0)m" })
        return .result(dialog: IntentDialog(stringLiteral: reply.message))
    }
}

struct ResumeScheduleIntent: AppIntent {
    static let title: LocalizedStringResource = "Resume Schedule"

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let reply = try IntentHooks.run(verb: .resume)
        return .result(dialog: IntentDialog(stringLiteral: reply.message))
    }
}

struct GetStatusIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Halflit Status"

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let reply = try IntentHooks.run(verb: .status)
        let text = reply.text(for: .status)
        return .result(value: text, dialog: IntentDialog(stringLiteral: text))
    }
}
