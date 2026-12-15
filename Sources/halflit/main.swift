import Foundation
import HalflitHooks

// halflit: the command line for Halflit (docs/SPEC.md 6.7). It asks the running app over macOS
// distributed notifications (local to this login session, no sockets, no network). When the app does
// not answer, status, next and doctor are worked out from the saved files, read only; commands that
// change something exit with code 3. All parsing lives in HalflitHooks, where it is tested.

enum ExitCode {
    static let done: Int32 = 0
    static let refused: Int32 = 1
    static let usage: Int32 = 2
    static let notRunning: Int32 = 3
}

func printError(_ text: String) {
    FileHandle.standardError.write(Data((text + "\n").utf8))
}

/// Sends `command` to the app and waits up to `IPCChannel.timeout` for its reply.
@MainActor func ask(_ command: HookCommand) -> HookReply? {
    let center = DistributedHookCenter()
    let id = UUID()
    let answer = Answer()
    center.observe(IPCChannel.reply) { info in
        if let reply = IPCReply.decode(info, expecting: id) { answer.reply = reply }
    }
    center.post(IPCChannel.request, userInfo: IPCRequest(id: id, command: command).userInfo)
    let deadline = Date().addingTimeInterval(IPCChannel.timeout)
    while answer.reply == nil, Date() < deadline {
        RunLoop.current.run(mode: .default, before: min(deadline, Date().addingTimeInterval(0.05)))
    }
    return answer.reply
}

@MainActor final class Answer {
    var reply: HookReply?
}

let invocation: CLIInvocation
do {
    invocation = try CLIInvocation.parse(Array(CommandLine.arguments.dropFirst()))
} catch {
    printError("halflit: \(error)")
    printError(CLIInvocation.usage)
    exit(ExitCode.usage)
}

guard case .run(let command) = invocation.action else {
    print(CLIInvocation.usage)
    exit(ExitCode.done)
}

let reply: HookReply
let code: Int32
if let answer = ask(command) {
    reply = answer
    code = answer.ok ? ExitCode.done : ExitCode.refused
} else if command.isReadOnly {
    let files = SavedFiles.load(directory: SavedFiles.defaultDirectory())
    reply = OfflineReply.reply(for: command, files: files, now: Date(), timeZone: .current,
                               macOS: ProcessInfo.processInfo.operatingSystemVersionString)
    code = ExitCode.done
} else {
    reply = .refused(.appNotRunning)
    code = ExitCode.notRunning
}

if invocation.json {
    print(reply.json())
} else if reply.ok {
    print(reply.text(for: command.verb))
} else {
    printError("halflit: \(reply.message)")
}
exit(code)
