import Darwin
import FarstickControl
import Foundation

/// The exit codes `farstickctl --help` lists.
private enum ExitCode {
    static let done: Int32 = 0
    static let refused: Int32 = 1
    static let usage: Int32 = 2
    static let unreachable: Int32 = 3
}

private func finish(_ response: LocalControlResponse, json: Bool) -> Never {
    if json, let line = try? LocalControlLine.encode(response) {
        FileHandle.standardOutput.write(line)
    } else if let error = response.error {
        FileHandle.standardError.write(Data("farstickctl: \(error.reason)\n".utf8))
    } else if let status = response.status {
        print(status.streaming
            ? "Stream: playing"
            : "Stream: none")
        print(status.acceptsInput
            ? "Input: accepted"
            : "Input: refused")
        if let reason = status.reason {
            print("Reason: \(reason)")
        }
        if !status.held.isEmpty {
            print("Held: \(status.held.joined(separator: " "))")
        }
    }
    switch response.error?.code {
    case nil:
        exit(ExitCode.done)
    case .usage:
        exit(ExitCode.usage)
    case .notReachable:
        exit(ExitCode.unreachable)
    default:
        exit(ExitCode.refused)
    }
}

private let arguments = Array(CommandLine.arguments.dropFirst())
private let commandLine: LocalControlCommandLine
do {
    commandLine = try LocalControlCommandLine(arguments)
} catch {
    // A value out of range is refused here, before anything is sent, so it counts as wrong usage
    let reason = (error as? LocalControlError)?.reason ?? "\(error)"
    finish(LocalControlResponse(error: LocalControlError(.usage, reason)), json: arguments.contains("--json"))
}

switch commandLine.command {
case .help:
    print(LocalControlCommandLine.usage)
    exit(ExitCode.done)
case .send(let request):
    let tool = Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])
    let path = commandLine.socket
        ?? LocalControlSocket.location(identifier: LocalControlSocket.identifier(forTool: tool)).path
    do {
        finish(try LocalControlConnection(path: path).send(request), json: commandLine.json)
    } catch {
        let failure = error as? LocalControlError ?? LocalControlError(.notReachable, "\(error)")
        finish(LocalControlResponse(error: failure), json: commandLine.json)
    }
}
