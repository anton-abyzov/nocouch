import SwiftUI

/// The Farstick mark: a thumbstick pushed out of its ring, with the signal leaving in the direction of the push.
///
/// The proportions are fractions of the side, so the app icon in `Tools/Packaging/app-icon.swift` draws the
/// same shape.
struct FarstickMark: View {
    /// How far the signal arcs have travelled, from 0 for none lit to 1 for both lit.
    var signal: Double = 1

    /// The mark, drawn to fill a square.
    var body: some View {
        Canvas { context, size in
            let side = min(size.width, size.height)
            func point(_ x: Double, _ y: Double) -> CGPoint {
                CGPoint(x: x * side, y: y * side)
            }
            func arc(_ centre: CGPoint, _ radius: Double, from: Double, to: Double) -> Path {
                Path { path in
                    path.addArc(
                        center: centre, radius: radius * side,
                        startAngle: .degrees(from), endAngle: .degrees(to), clockwise: false
                    )
                }
            }
            func stroke(_ width: Double) -> StrokeStyle {
                StrokeStyle(lineWidth: width * side, lineCap: .round)
            }
            let base = point(0.41, 0.59)
            let cap = point(0.50, 0.50)
            context.stroke(arc(base, 0.33, from: 8, to: 262), with: .style(.primary.opacity(0.9)), style: stroke(0.06))
            for (index, radius) in [0.335, 0.455].enumerated() {
                let lit = min(1, max(0, signal * 2 - Double(index)))
                context.stroke(
                    arc(cap, radius, from: -76, to: -14),
                    with: .color(Palette.accent.opacity(0.25 + 0.75 * lit)),
                    style: stroke(0.06)
                )
            }
            let radius = 0.205 * side
            context.fill(
                Path(ellipseIn: CGRect(x: cap.x - radius, y: cap.y - radius, width: radius * 2, height: radius * 2)),
                with: .color(Palette.accent)
            )
            context.stroke(
                Path(ellipseIn: CGRect(x: cap.x - radius, y: cap.y - radius, width: radius * 2, height: radius * 2)
                    .insetBy(dx: radius * 0.34, dy: radius * 0.34)),
                with: .color(.black.opacity(0.35)),
                style: stroke(0.022)
            )
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

/// The mark with its signal travelling while a connection is in progress, and still otherwise.
struct FarstickAnimatedMark: View {
    /// Whether a connection is in progress.
    let isConnecting: Bool

    /// The mark, animated only while connecting and when motion is allowed.
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !isConnecting)) { timeline in
            let phase = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.4) / 1.4
            FarstickMark(signal: isConnecting ? min(1, phase * 1.5) : 1)
        }
    }
}
