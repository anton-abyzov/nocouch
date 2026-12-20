import ChiakiModels
import PlatformUI
import SwiftUI
import DesignSystem

/// Draggable diagnostics panel positioned at the top leading corner of the stream, plus the legend for an
/// active video analysis mode.
struct StreamDiagnosticsOverlay: View {
    /// Detail level of the diagnostics panel.
    typealias Level = StreamDiagnosticsAppearance.Level
    /// Glass style of the diagnostics surfaces.
    typealias Glass = StreamDiagnosticsAppearance.Glass
    /// How many cards the detailed panel lays side by side when the room allows.
    static let wideColumns = 5
    /// How many cards the detailed panel lays side by side when five do not fit.
    static let mediumColumns = 3
    /// How many cards the detailed panel lays side by side when three do not fit.
    static let twoColumns = 2
    /// How many cards the detailed panel lays side by side on the narrowest screens.
    static let narrowColumns = 1
    /// The margin between the overlay's surfaces and the screen edge, before the screen's own side inset.
    static let edgeMargin: CGFloat = 28
    /// The margin on a compact screen, narrow enough for a phone in landscape to fit every card in one row.
    static let compactEdgeMargin: CGFloat = 16
    /// The height of the stream's top controls row below the top chrome inset, which the panel starts under.
    static let topControlsRow: CGFloat = 56
    /// How far the detailed panel fades out at the bottom of the screen when it scrolls.
    static let scrollFade: CGFloat = 28
    /// The least room a dragged panel keeps from the screen's edges, so all of it stays on screen and can be
    /// dragged back.
    static let screenGap: CGFloat = 8

    /// Report the panel shows.
    let report: StreamDiagnosticsReport
    /// Detail level, glass and layout the overlay is drawn with.
    let appearance: StreamDiagnosticsAppearance
    /// Active video analysis mode, which shows its legend when not off.
    let analysisMode: StreamVideoAnalysisMode
    /// Called when a detail level is picked.
    var selectLevel: (Level) -> Void = { _ in }
    /// Called when a glass style is picked.
    var selectGlass: (Glass) -> Void = { _ in }
    /// Called when a layout is picked.
    var selectLayout: (StreamDiagnosticsAppearance.Layout) -> Void = { _ in }
    #if DEBUG
        /// Where the preview starts the panel, as if dragged there, to check it stays on screen.
        var previewOffset = CGSize.zero
    #endif
    /// How far the panel is being dragged, reset when a drag ends or is cancelled.
    @GestureState private var dragOffset = CGSize.zero
    @State private var settledOffset = CGSize.zero
    /// The room the panel moves in, after the screen edges' margins.
    @State private var room = CGSize.zero
    /// The panel's size, so it is never dragged, or grown by a new level, past the screen's edges.
    @State private var panelSize = CGSize.zero
    @Environment(\.screenLayout) private var layout
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        ZStack {
            if shown.level.visible {
                let offset = clamped(CGSize(
                    width: settledOffset.width + dragOffset.width,
                    height: settledOffset.height + dragOffset.height
                ))
                fittedPanel
                    .environment(\.colorScheme, .dark)
                    .onGeometryChange(for: CGSize.self, of: \.size) {
                        panelSize = $0
                        // A panel grown by a new level stays where it shows, so the next drag starts from there
                        settledOffset = clamped(settledOffset)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .onGeometryChange(for: CGSize.self, of: \.size) {
                        room = $0
                        settledOffset = clamped(settledOffset)
                    }
                    .padding(.horizontal, edgeMargin + layout.sideInset)
                    .padding(.top, layout.topChromeInset + Self.topControlsRow)
                    .padding(.bottom, edgeMargin)
                    .offset(offset)
            }
            if analysisMode != .off {
                ViewThatFits(in: .vertical) {
                    StreamVideoAnalysisLegend(mode: analysisMode, report: report)
                    // On a screen too short for the legend it scrolls rather than running off the top
                    ScrollView(.vertical) {
                        StreamVideoAnalysisLegend(mode: analysisMode, report: report)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .scrollIndicatorsFlash(onAppear: true)
                    .frame(maxWidth: StreamVideoAnalysisLegend.maximumWidth)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .padding(.leading, edgeMargin + layout.sideInset)
                .padding(.trailing, edgeMargin + layout.sideInset)
                .padding(.top, layout.topChromeInset + edgeMargin)
                .padding(.bottom, edgeMargin)
            }
        }
        #if DEBUG
        .onAppear {
            if previewOffset != .zero {
                settledOffset = previewOffset
            }
        }
        #endif
    }

    private var fittedPanel: some View {
        ViewThatFits(in: .vertical) {
            columnFittedPanel
                .contentShape(.rect)
                .highPriorityGesture(dragGesture)
            ScrollView(.vertical) {
                columnFittedPanel
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicatorsFlash(onAppear: true)
            // The panel fades out at the bottom edge, so it reads as continuing below rather than cut off, and
            // ends that far above it, so its last row scrolls clear of the fade
            .contentMargins(.bottom, Self.scrollFade, for: .scrollContent)
            .mask {
                VStack(spacing: 0) {
                    Rectangle()
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                        .frame(height: Self.scrollFade)
                }
            }
            // The scroll view takes the screen's width, which the columns are then chosen for, rather than the
            // narrowest panel's
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }

    private var columnFittedPanel: some View {
        ViewThatFits(in: .horizontal) {
            panel(columns: Self.wideColumns)
            panel(columns: Self.mediumColumns)
            panel(columns: Self.twoColumns)
            panel(columns: Self.narrowColumns)
        }
    }

    /// The appearance drawn: the chosen one, with ``Level/full`` shown as ``Level/standard`` on a screen too
    /// short for it.
    private var shown: StreamDiagnosticsAppearance {
        var shown = appearance
        shown.level = appearance.level.shown(fullFits: !layout.isShort)
        return shown
    }

    private var edgeMargin: CGFloat {
        layout.isCompact
            ? Self.compactEdgeMargin
            : Self.edgeMargin
    }

    /// Glass style to draw with, forced to solid when Reduce Transparency is on.
    var glass: Glass {
        if reduceTransparency {
            return .solid
        }
        return appearance.glass
    }

    @ViewBuilder private func panel(columns: Int) -> some View {
        let floating = shown.layout == .floating && shown.level != .compact
        let content = StreamDiagnosticsPanel(
            report: report,
            level: shown.level,
            floating: floating
                ? glass
                : nil,
            controls: StreamDiagnosticsControls(
                appearance: shown,
                selectLevel: selectLevel,
                selectGlass: selectGlass,
                selectLayout: selectLayout
            ),
            columns: columns
        )
        switch shown.level {
        case .off:
            EmptyView()
        case .compact:
            content
                .modifier(StreamDiagnosticsSurface(glass: glass, tone: report.overallTone, shape: .capsule))
        case .standard, .full:
            if floating {
                GlassEffectContainer(spacing: 8) {
                    content
                }
            } else {
                content
                    .modifier(StreamDiagnosticsSurface(
                        glass: glass,
                        tone: report.overallTone,
                        shape: .rect(cornerRadius: 20)
                    ))
            }
        }
    }

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .updating($dragOffset) { value, offset, _ in
                offset = value.translation
            }
            .onEnded {
                settledOffset = clamped(CGSize(
                    width: settledOffset.width + $0.translation.width,
                    height: settledOffset.height + $0.translation.height
                ))
            }
    }

    /// An offset held so the whole panel stays on screen; see ``clamped(_:room:panel:reach:)``.
    ///
    /// - Parameter offset: The offset asked for.
    /// - Returns: The offset that keeps the panel on screen.
    private func clamped(_ offset: CGSize) -> CGSize {
        Self.clamped(offset, room: room, panel: panelSize, reach: reach)
    }

    /// How far past the room the panel may be dragged on each side: to ``screenGap`` from the screen's edges, over
    /// the bars beside the picture and the screen's side insets. On a Mac it rises no further than the top
    /// controls row, clear of the window's title bar.
    private var reach: EdgeInsets {
        let side = max(0, edgeMargin + layout.sideInset - Self.screenGap)
        let chrome = ScreenLayout.titleBarChrome
            ? 0
            : max(0, layout.topChromeInset - Self.screenGap)
        return EdgeInsets(
            top: Self.topControlsRow + chrome,
            leading: side,
            bottom: max(0, edgeMargin - Self.screenGap),
            trailing: side
        )
    }

    /// An offset held so the whole panel stays on screen: it may move past the room by `reach` on each side, but
    /// no further, and on an axis where the panel is larger than that it stays where it starts.
    ///
    /// - Parameters:
    ///   - offset: The offset asked for, from the room's top leading corner.
    ///   - room: The room the panel starts in.
    ///   - panel: The panel's size.
    ///   - reach: How far past each side of the room the panel may go.
    /// - Returns: The offset that keeps the panel on screen.
    static func clamped(_ offset: CGSize, room: CGSize, panel: CGSize, reach: EdgeInsets) -> CGSize {
        CGSize(
            width: clamp(
                offset.width,
                lower: -reach.leading,
                upper: room.width - panel.width + reach.trailing
            ),
            height: clamp(offset.height, lower: -reach.top, upper: room.height - panel.height + reach.bottom)
        )
    }

    private static func clamp(_ value: CGFloat, lower: CGFloat, upper: CGFloat) -> CGFloat {
        guard upper >= lower else {
            return 0
        }
        return min(max(value, lower), upper)
    }
}

/// Legend for the active video analysis mode, with the HDR state and colour description of the stream.
struct StreamVideoAnalysisLegend: View {
    /// The widest the legend grows.
    static let maximumWidth: CGFloat = 430

    /// Analysis mode the legend explains.
    let mode: StreamVideoAnalysisMode
    /// Report supplying the HDR label and colour description.
    let report: StreamDiagnosticsReport

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(mode.title)
                    .font(.headline)
                Spacer()
                Text(report.hdrLongLabel)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(report.hdrTone.color)
            }
            if mode == .hdrHeatmap {
                LinearGradient(
                    colors: [.blue, .cyan, .green, .yellow, .red, .purple],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(height: 12)
                .clipShape(.capsule)
                HStack {
                    legendValue(Text(verbatim: "0"))
                    Spacer()
                    legendValue(Text(verbatim: "100"))
                    Spacer()
                    legendValue(Text(verbatim: "203"))
                    Spacer()
                    legendValue(Text(verbatim: "400"))
                    Spacer()
                    legendValue(Text(.playbackDiagnosticsLegendNitsMaximum))
                }
                if report.lightReadings {
                    HStack(alignment: .top, spacing: 18) {
                        if report.markerVisible {
                            legendStat(report.markerTitle, value: report.nits(report.light.markerNits))
                        }
                        legendStat(.playbackDiagnosticsLegendPeak, value: report.nits(report.light.peakNits))
                        if report.lightMeasured {
                            legendStat(
                                .playbackDiagnosticsLegendMaxCll,
                                value: report.nits(report.light.maxCLL)
                            )
                            legendStat(
                                .playbackDiagnosticsLegendAboveSdrWhite,
                                value: .verbatim(report.aboveWhite),
                                tone: report.aboveWhiteTone
                            )
                        }
                    }
                    if let note = report.sdrLegendNote {
                        Text(note)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let hint = report.markerHint {
                        Text(hint)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            } else {
                HStack(spacing: 18) {
                    legendSwatch(.cyan, label: .playbackDiagnosticsLegendAboveReferenceWhite)
                    legendSwatch(.purple, label: .playbackDiagnosticsLegendNearPeak)
                }
            }
            Text(report.colourDescription)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(maxWidth: Self.maximumWidth)
        .glassPanel(.medium)
    }

    private func legendStat(
        _ label: LocalizedStringResource,
        value: LocalizedStringResource,
        tone: StreamDiagnosticsReport.Tone = .neutral
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.callout.monospacedDigit().weight(.semibold))
                .foregroundStyle(tone.color)
        }
    }

    private func legendValue(_ value: Text) -> some View {
        value
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)
    }

    private func legendSwatch(_ color: Color, label: LocalizedStringResource) -> some View {
        Label {
            Text(label)
        } icon: {
            RoundedRectangle(cornerRadius: 3)
                .fill(color)
                .frame(width: 18, height: 12)
        }
        .font(.caption)
    }
}

/// Draws content on the diagnostics surface for a glass style, tinting it by health tone when that style is
/// chosen.
struct StreamDiagnosticsSurface<S: Shape>: ViewModifier {
    /// Glass style of the surface.
    let glass: StreamDiagnosticsAppearance.Glass
    /// Health tone used by the health-tint style.
    let tone: StreamDiagnosticsReport.Tone
    /// Shape of the surface.
    let shape: S

    /// Applies the glass effect or solid background for the glass style.
    func body(content: Content) -> some View {
        switch glass {
        case .regular:
            content
                .glassEffect(AppGlass.panel, in: shape)
        case .clear:
            content
                .glassEffect(.clear, in: shape)
        case .clearDimmed:
            content
                .background(.black.opacity(0.32), in: shape)
                .glassEffect(.clear, in: shape)
        case .healthTint:
            content
                .glassEffect(.regular.tint(tint), in: shape)
        case .solid:
            content
                .background(Color(white: 0.1), in: shape)
                .overlay(shape.stroke(.white.opacity(0.12), lineWidth: 0.5))
        }
    }

    private var tint: Color {
        switch tone {
        case .neutral, .good:
            .black.opacity(0.2)
        case .warning:
            .orange.opacity(0.26)
        case .bad:
            .red.opacity(0.3)
        }
    }
}

/// Line chart of recent values, right-aligned within the history window and scaled to their range.
struct StreamDiagnosticsSparkline: View {
    /// Values to plot, oldest first.
    let values: [Double]
    /// Stroke colour of the line.
    let color: Color

    var body: some View {
        Canvas { context, size in
            guard values.count > 1 else {
                return
            }
            let low = values.min() ?? 0
            let high = values.max() ?? 0
            let span = max(high - low, max(abs(high) * 0.1, 0.001))
            let step = size.width / CGFloat(StreamDiagnosticsHistory.capacity - 1)
            let start = CGFloat(StreamDiagnosticsHistory.capacity - values.count) * step
            var path = Path()
            for (index, value) in values.enumerated() {
                let point = CGPoint(
                    x: start + CGFloat(index) * step,
                    y: size.height - 1 - CGFloat((value - low) / span) * (size.height - 2)
                )
                if index == 0 {
                    path.move(to: point)
                } else {
                    path.addLine(to: point)
                }
            }
            context.stroke(path, with: .color(color), lineWidth: 1.3)
        }
        .accessibilityHidden(true)
    }
}

/// Timeline of the diagnostics history window with coloured marks where each event occurred.
struct StreamDiagnosticsEventStrip: View {
    /// History whose event marks are drawn.
    let history: StreamDiagnosticsHistory

    var body: some View {
        Canvas { context, size in
            let slot = size.width / CGFloat(StreamDiagnosticsHistory.capacity)
            context.fill(
                Path(CGRect(x: 0, y: size.height / 2 - 1, width: size.width, height: 2)),
                with: .color(.white.opacity(0.18))
            )
            for event in StreamDiagnosticsHistory.Event.allCases {
                for index in history.marks(event) {
                    let rect = CGRect(
                        x: CGFloat(index) * slot,
                        y: 0,
                        width: max(slot, 2),
                        height: size.height
                    )
                    context.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(event.color))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// Colours for drawing figures in each health tone.
extension StreamDiagnosticsReport.Tone {
    /// Indicator colour for the tone, used for dots, icons and outlines.
    var color: Color {
        switch self {
        case .neutral:
            .white
        case .good:
            .green
        case .warning:
            .yellow
        case .bad:
            .red
        }
    }

    /// Softer colour for headline values in the tone, using the primary style when neutral.
    var headlineColor: Color {
        switch self {
        case .neutral:
            .primary
        case .good:
            Color(red: 0.49, green: 0.88, blue: 0.75)
        case .warning:
            Color(red: 0.97, green: 0.73, blue: 0.33)
        case .bad:
            Color(red: 1, green: 0.66, blue: 0.66)
        }
    }

    /// Sparkline colour for the tone, a pale blue when neutral.
    var sparklineColor: Color {
        switch self {
        case .neutral:
            Color(red: 0.61, green: 0.78, blue: 0.94)
        case .good, .warning, .bad:
            headlineColor
        }
    }
}

/// Legend titles and colours for diagnostics history events.
extension StreamDiagnosticsHistory.Event {
    /// Short legend title for the event.
    var title: LocalizedStringResource {
        switch self {
        case .networkLoss:
            .playbackDiagnosticsEventFramesLost
        case .audioUnderrun:
            .playbackDiagnosticsEventAudioUnderrun
        case .renderOverBudget:
            .playbackDiagnosticsEventRenderOverBudget
        case .decodeError:
            .playbackDiagnosticsEventDecodeError
        }
    }

    /// Colour of the event's marks in the event strip and legend.
    var color: Color {
        switch self {
        case .networkLoss:
            Color(red: 0.61, green: 0.78, blue: 0.94)
        case .audioUnderrun:
            Color(red: 0.97, green: 0.73, blue: 0.33)
        case .renderOverBudget:
            Color(red: 0.89, green: 0.29, blue: 0.29)
        case .decodeError:
            Color(red: 0.69, green: 0.55, blue: 0.95)
        }
    }
}
