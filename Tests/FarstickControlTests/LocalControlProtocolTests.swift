import FarstickControl
import Foundation
import Testing

private func request(_ line: String) throws -> LocalControlRequest {
    try LocalControlRequest(line: Data(line.utf8))
}

private func code(_ line: String) -> LocalControlError.Code? {
    do {
        _ = try request(line)
        return nil
    } catch {
        return (error as? LocalControlError)?.code
    }
}

@Test func everyRequestSurvivesTheTripThroughALine() throws {
    let requests: [LocalControlRequest] = try [
        .status,
        .release,
        .press(LocalControlPress(LocalControlButton.allCases.prefix(6).map(\.rawValue), holdMilliseconds: 40)),
        .stick(LocalControlStick("right", x: -1, y: 0.25, holdMilliseconds: 5000))
    ]
    for sent in requests {
        var line = try LocalControlLine.encode(sent)
        let end = line.removeLast()
        #expect(end == 0x0A)
        #expect(!line.contains(0x0A))
        #expect(try LocalControlRequest(line: line) == sent)
    }
}

@Test func aRequestWithoutAHoldUsesTheDefault() throws {
    let press = try request(#"{"version":1,"type":"press","controls":["l3","r3"]}"#)
    #expect(press == .press(try LocalControlPress(["l3", "r3"], holdMilliseconds: 120)))
    #expect(press.holdMilliseconds == 120)
}

@Test func holdsStayInsideTheirLimits() throws {
    for hold in [40, 5000] {
        #expect(code(#"{"version":1,"type":"press","controls":["ps"],"holdMilliseconds":\#(hold)}"#) == nil)
    }
    for hold in [-1, 0, 39, 5001, Int.max] {
        #expect(code(#"{"version":1,"type":"press","controls":["ps"],"holdMilliseconds":\#(hold)}"#)
            == .invalidRequest)
        #expect(code(#"{"version":1,"type":"stick","side":"left","x":0,"y":1,"holdMilliseconds":\#(hold)}"#)
            == .invalidRequest)
    }
}

@Test func aPressTakesOneToSixKnownControls() throws {
    #expect(throws: LocalControlError.self) {
        try LocalControlPress([])
    }
    #expect(throws: LocalControlError.self) {
        try LocalControlPress(LocalControlButton.allCases.prefix(7).map(\.rawValue))
    }
    #expect(throws: LocalControlError.self) {
        try LocalControlPress(["L3"])
    }
    #expect(try LocalControlPress(["l3", "r3", "l3"]).controls == [.l3, .r3])
}

@Test func stickAxesMustBeFiniteAndInRange() throws {
    for bad in [Double.nan, .infinity, -.infinity, 1.01, -1.01] {
        #expect(throws: LocalControlError.self) {
            try LocalControlStick("left", x: bad, y: 0)
        }
        #expect(throws: LocalControlError.self) {
            try LocalControlStick("left", x: 0, y: bad)
        }
    }
    #expect(throws: LocalControlError.self) {
        try LocalControlStick("middle", x: 0, y: 0)
    }
}

@Test func badLinesGetACodeThatSaysWhy() {
    #expect(code("") == .malformed)
    #expect(code("press cross") == .malformed)
    #expect(code("[]") == .malformed)
    #expect(code(#"{"type":"status"}"#) == .malformed)
    #expect(code(#"{"version":2,"type":"status"}"#) == .unsupportedVersion)
    #expect(code(#"{"version":1,"type":"macro"}"#) == .malformed)
    #expect(code(#"{"version":1,"type":"press"}"#) == .malformed)
    #expect(code(#"{"version":1,"type":"press","controls":"cross"}"#) == .malformed)
    #expect(code(#"{"version":1,"type":"stick","side":"left","x":1e999,"y":0}"#) != nil)
    #expect(code(#"{"version":1,"type":"status"}"# + String(repeating: " ", count: 4096)) == .malformed)
}

@Test func aBadFieldIsNamedInsteadOfCalledInvalidJSON() {
    for line in [
        #"{"version":1,"type":"press","controls":["ps"],"holdMilliseconds":120.5}"#,
        #"{"version":1,"type":"press","controls":["ps"],"holdMilliseconds":1e30}"#
    ] {
        #expect {
            try request(line)
        } throws: { error in
            (error as? LocalControlError)?.code == .invalidRequest
                && (error as? LocalControlError)?.reason.contains("whole number") == true
        }
    }
    #expect {
        try request(#"{"version":1,"type":"press","controls":null}"#)
    } throws: { error in
        (error as? LocalControlError)?.reason.contains("controls") == true
    }
}

@Test func theAnswerToAHugeControlNameStillFitsALine() throws {
    let name = "x" + String(repeating: "\u{0301}", count: 1900)
    let line = Data(#"{"version":1,"type":"press","controls":["\#(name)"]}"#.utf8)
    #expect(line.count <= LocalControlLimits.lineBytes)
    do {
        _ = try LocalControlRequest(line: line)
        Issue.record("The name was accepted")
    } catch let error as LocalControlError {
        #expect(error.code == .invalidRequest)
        #expect(try LocalControlLine.encode(LocalControlResponse(error: error)).count
            <= LocalControlLimits.lineBytes)
    }
}

@Test func responsesCarryTheirStatusOrTheirError() throws {
    let status = LocalControlStatus(streaming: true, acceptsInput: false, reason: "A menu is open.", held: ["l3"])
    for sent in [
        LocalControlResponse(),
        LocalControlResponse(status: status),
        LocalControlResponse(error: LocalControlError(.noStream, "No stream is playing."))
    ] {
        let line = try LocalControlLine.encode(sent)
        #expect(try JSONDecoder().decode(LocalControlResponse.self, from: line) == sent)
        #expect(sent.ok == (sent.error == nil))
    }
}

@Test func theSocketSitsInItsOwnFolderAndLongPathsAreRefused() throws {
    let socket = LocalControlSocket.location(in: URL(fileURLWithPath: "/tmp/data", isDirectory: true))
    #expect(socket.path == "/tmp/data/control/socket")
    #expect(LocalControlSocket.longestPath == 103)
    let longest = "/" + String(repeating: "a", count: 102)
    #expect(try LocalControlSocket.withAddress(longest) { _, _ in 7 } == 7)
    #expect(throws: LocalControlSocketError.self) {
        try LocalControlSocket.withAddress(longest + "a") { _, _ in 0 }
    }
}

@Test func theToolTalksToTheAppItIsInside() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("fs-\(UUID().uuidString)")
    defer {
        try? FileManager.default.removeItem(at: root)
    }
    let contents = root.appendingPathComponent("Some.app/Contents")
    let helpers = contents.appendingPathComponent("Helpers")
    try FileManager.default.createDirectory(at: helpers, withIntermediateDirectories: true)
    let tool = helpers.appendingPathComponent("farstickctl")
    try Data().write(to: tool)
    #expect(LocalControlSocket.identifier(forTool: tool) == LocalControlSocket.releaseIdentifier)
    let plist = try PropertyListSerialization.data(
        fromPropertyList: ["CFBundleIdentifier": "example.debug"], format: .xml, options: 0
    )
    try plist.write(to: contents.appendingPathComponent("Info.plist"))
    let link = root.appendingPathComponent("link")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: tool)
    #expect(LocalControlSocket.identifier(forTool: tool) == "example.debug")
    #expect(LocalControlSocket.identifier(forTool: link) == "example.debug")
}

@Test func nobodyListeningIsReportedAsNotReachable() {
    #expect {
        try LocalControlConnection(path: "/tmp/fs-\(UUID().uuidString)")
    } throws: { error in
        (error as? LocalControlError)?.code == .notReachable
    }
}
