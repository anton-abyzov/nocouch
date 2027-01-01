import ChiakiModels
import ChiakiTestSupport
import PlatformUI
import SwiftUI
import Testing
@testable import ChiakiFeatures

@MainActor @Test func theActivityKeepsTheLatestControlsForTheBadge() {
    let activity = LocalControlActivity()
    #expect(activity.changes == 0)
    activity.show([.leftStickButton, .rightStickButton])
    activity.show([.leftStickButton, .rightStickButton])
    #expect(activity.changes == 1)
    activity.show([])
    #expect(activity.held.isEmpty)
    #expect(activity.latest == [.leftStickButton, .rightStickButton])
    #expect(activity.changes == 2)
    #expect(LocalControlBadge.names(activity.latest) == "L3 + R3")
}

/// Draws the badge over a flat colour off screen; the picture is kept when `CHIAKI_RENDER_CHECK_DIR` is set.
@MainActor @Test(.requiresWindowServer) func theBadgeShowsWhileAClientActsAndGoesAfterwards() async throws {
    let activity = LocalControlActivity()
    let window = HeadlessWindow(
        contentRect: CGRect(x: 0, y: 0, width: 640, height: 360),
        styleMask: [.borderless], backing: .buffered, defer: false
    )
    let host = NSHostingView(rootView: Color.blue.overlay {
        LocalControlBadge()
    }
    .environment(\.localControlActivity, activity))
    window.contentView = host
    window.orderFrontRegardless()
    defer {
        window.close()
    }
    func picture() async throws -> NSBitmapImageRep {
        try await Task.sleep(for: .milliseconds(600))
        host.layoutSubtreeIfNeeded()
        let image = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: image)
        return image
    }
    let empty = try await picture().tiffRepresentation
    activity.show([.leftStickButton, .rightStickButton])
    let shown = try await picture()
    #expect(shown.tiffRepresentation != empty)
    if let directory = ProcessInfo.processInfo.environment["CHIAKI_RENDER_CHECK_DIR"] {
        try shown.representation(using: .png, properties: [:])?
            .write(to: URL(fileURLWithPath: directory).appendingPathComponent("local-control-badge.png"))
    }
    activity.show([])
    #expect(try await picture().tiffRepresentation != empty)
    try await Task.sleep(for: LocalControlBadge.linger)
    #expect(try await picture().tiffRepresentation == empty)
    // A press that starts and ends before the view updates is still shown
    activity.show([.cross])
    activity.show([])
    #expect(try await picture().tiffRepresentation != empty)
}

@MainActor @Test func localControlBadgeMirrorsDirectionsOnlyWhileHeld() throws {
    let activity = LocalControlActivity()
    activity.show([.leftStickUp, .leftStickRight, .rightStickLeft, .cross])
    let diagonal = try #require(activity.direction(for: .left))
    #expect(diagonal.x > 0 && diagonal.y == -diagonal.x)
    #expect(abs(hypot(diagonal.x, diagonal.y) - 1) < 0.0001)
    #expect(activity.direction(for: .right) == CGPoint(x: -1, y: 0))
    activity.show([.leftStickUp, .leftStickDown, .rightStickLeft, .rightStickRight])
    #expect(activity.direction(for: .left) == nil)
    #expect(activity.direction(for: .right) == nil)
    activity.show([.leftStickButton])
    #expect(activity.direction(for: .left) == nil)
    #expect(activity.direction(for: .right) == nil)
    activity.show([])
    #expect(activity.latest == [.leftStickButton])
    #expect(activity.held.isEmpty)
}
