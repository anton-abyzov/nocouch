import ChiakiClients
import Dependencies
import SwiftUI

/// The HDR heatmap's brightness marker, drawn above the stream menu and the statistics so they never hide it.
///
/// The ring follows the marker on every frame, as the pointer, a touch or the controller moves it.
struct BrightnessMarkerRing: View {
    @Dependency(\.streamSession) private var streamSession

    /// The ring.
    var body: some View {
        GeometryReader { proxy in
            let origin = proxy.frame(in: .global).origin
            TimelineView(.animation) { _ in
                if let ring = streamSession.markerRing() {
                    let stroke = max(ring.height / 20, 1)
                    ZStack {
                        Circle()
                            .stroke(.black, lineWidth: stroke * 5)
                        Circle()
                            .stroke(.white, lineWidth: stroke * 2)
                    }
                    .frame(width: ring.width, height: ring.height)
                    .position(x: ring.midX - origin.x, y: ring.midY - origin.y)
                }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
