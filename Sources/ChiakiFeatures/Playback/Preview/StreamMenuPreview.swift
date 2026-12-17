#if os(iOS) && DEBUG
    import ChiakiModels
    import DesignSystem
    import ComposableArchitecture
    import SwiftUI

    /// Shows the stream menu over a stand-in picture, without a stream, when the `CHIAKI_STREAM_MENU_PREVIEW`
    /// environment variable is set, so its layout can be checked in the simulator in debug builds.
    struct StreamMenuPreview: ViewModifier {
        /// Whether the preview was asked for.
        static var requested: Bool {
            ProcessInfo.processInfo.environment["CHIAKI_STREAM_MENU_PREVIEW"] != nil
        }

        /// Whether the statistics preview was asked for, with `CHIAKI_STATS_PREVIEW`.
        static var statisticsRequested: Bool {
            statisticsOptions != nil
        }

        /// The statistics preview's options: `compact` or `standard` for that level instead of full, `hdr` for
        /// an HDR stream with its light measured and the brightness heatmap on, `floating` for the floating
        /// layout, and `right` for the panel dragged past the right edge.
        static var statisticsOptions: String? {
            ProcessInfo.processInfo.environment["CHIAKI_STATS_PREVIEW"]
        }

        func body(content: Content) -> some View {
            if Self.requested {
                content.overlay {
                    StreamMenuPreviewScreen()
                }
            } else if Self.statisticsRequested {
                content.overlay {
                    StatisticsPreviewScreen()
                }
            } else {
                content
            }
        }
    }

    /// The stand-in picture with the statistics over it, from made-up figures.
    private struct StatisticsPreviewScreen: View {
        private let options = StreamMenuPreview.statisticsOptions ?? ""

        private var level: StreamDiagnosticsAppearance.Level {
            if options.contains("compact") {
                return .compact
            }
            return options.contains("standard")
                ? .standard
                : .full
        }

        private var hdr: Bool {
            options.contains("hdr")
        }

        var body: some View {
            ZStack {
                LinearGradient(
                    colors: [.indigo, .teal, .orange],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .ignoresSafeArea()
                StreamDiagnosticsOverlay(
                    report: StreamDiagnosticsReport(telemetry: StreamTelemetry(
                        statistics: hdr
                            ? Self.hdrStatistics
                            : Self.statistics,
                        sourceFPS: 59.9,
                        presentedFPS: 59.9,
                        bitrateMbps: 14.2,
                        lossPercent: 0.1
                    )),
                    appearance: StreamDiagnosticsAppearance(
                        level: level,
                        layout: options.contains("floating")
                            ? .floating
                            : .sheet
                    ),
                    analysisMode: hdr
                        ? .hdrHeatmap
                        : .off
                    ,
                    previewOffset: options.contains("right")
                        ? CGSize(width: 5000, height: 0)
                        : .zero
                )
            }
            // Laid out over the whole screen and measured from it, as the stream is
            .ignoresSafeArea(.container)
            .screenLayout()
        }

        static var statistics: RenderStatistics {
            var statistics = RenderStatistics()
            statistics.received = 2400
            statistics.bytes = 173_500_000
            statistics.surfaces = 2400
            statistics.completed = 2398
            statistics.rttPresent = true
            statistics.rttSmoothedMicroseconds = 3000
            statistics.rttVariationMicroseconds = 1000
            statistics.rttRecentMaxMicroseconds = 7200
            statistics.rttP99Microseconds = 8800
            statistics.requestedHeight = 1080
            statistics.requestedFPS = 60
            statistics.requestedBitrate = 15000
            statistics.requestedHEVC = true
            statistics.streamSeconds = 142
            statistics.sourceWidth = 1920
            statistics.sourceHeight = 1080
            statistics.outputWidth = 2622
            statistics.outputHeight = 1206
            statistics.presentationFrameRate = 60
            statistics.displayMaximumFPS = 120
            statistics.audioChannels = 2
            statistics.audioSampleRate = 48000
            statistics.audioReceivedChannels = 2
            statistics.audioReceivedSampleRate = 48000
            return statistics
        }

        static var hdrStatistics: RenderStatistics {
            var statistics = statistics
            statistics.requestedHDR = true
            statistics.perceptualQuantizer = true
            statistics.light.measurements = 600
            statistics.light.seconds = 10
            statistics.light.peakNits = 812
            statistics.light.averageNits = 96
            statistics.light.abovePercent = 4.2
            statistics.light.maxCLL = 1000
            statistics.light.maxFALL = 220
            return statistics
        }
    }

    /// The stand-in picture with the stream menu open over it. The menu edits and saves the simulator's real
    /// console stream settings.
    private struct StreamMenuPreviewScreen: View {
        @State private var store = Store(initialState: StreamMenuReducer.State(context: .console(.local))) {
            StreamMenuReducer()
        }

        var body: some View {
            ZStack {
                LinearGradient(
                    colors: [.indigo, .teal, .orange],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .ignoresSafeArea()
                StreamMenuOverlay(store: store, stopTitle: .playbackExitLeaveGame)
            }
            .environment(\.streamDock, .expanded)
            .task {
                store.send(.load)
                try? await Task.sleep(for: .milliseconds(600))
                store.send(.open)
            }
        }
    }
#endif
