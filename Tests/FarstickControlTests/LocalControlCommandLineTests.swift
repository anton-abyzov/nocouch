import FarstickControl
import Testing

private func parse(_ line: String) throws -> LocalControlCommandLine {
    try LocalControlCommandLine(line.split(separator: " ").map(String.init))
}

private func request(_ line: String) throws -> LocalControlRequest? {
    guard case .send(let request) = try parse(line).command else {
        return nil
    }
    return request
}

@Test func commandsBecomeRequests() throws {
    #expect(try request("status") == .status)
    #expect(try request("release") == .release)
    #expect(try request("press l3 r3") == .press(LocalControlPress(["l3", "r3"])))
    #expect(try request("press l3 r3 --hold 200")
        == .press(LocalControlPress(["l3", "r3"], holdMilliseconds: 200)))
    #expect(try request("press --hold 200 cross")
        == .press(LocalControlPress(["cross"], holdMilliseconds: 200)))
    #expect(try request("stick left 0 1 --hold 300")
        == .stick(LocalControlStick("left", x: 0, y: 1, holdMilliseconds: 300)))
    #expect(try request("stick right -1 -0.5") == .stick(LocalControlStick("right", x: -1, y: -0.5)))
}

@Test func optionsApplyAnywhere() throws {
    let line = try parse("--json status --socket /tmp/x")
    #expect(line.json)
    #expect(line.socket == "/tmp/x")
    #expect(try !parse("status").json)
}

@Test func helpWinsAndIsShownWithoutArguments() throws {
    #expect(try parse("").command == .help)
    #expect(try parse("--help").command == .help)
    #expect(try parse("press nothing --help").command == .help)
    for control in LocalControlButton.allCases {
        #expect(LocalControlCommandLine.usage.contains(control.rawValue))
    }
}

@Test(arguments: [
    "jump", "press", "press l9", "press cross --hold", "press cross --hold soon", "press cross --hold 39",
    "press cross --hold 5001", "press cross --repeat 3", "press up down left right l1 l2 l3", "stick left 1",
    "stick left up 1", "stick left 2 0", "stick left nan 0", "stick middle 0 0", "status cross",
    "release --hold 200", "--json", "status --socket"
])
func wrongUsageIsRefused(_ line: String) {
    #expect(throws: LocalControlError.self) {
        try parse(line)
    }
}
