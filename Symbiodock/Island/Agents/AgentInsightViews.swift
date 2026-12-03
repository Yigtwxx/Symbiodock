import AppKit
import SwiftUI
import SymbiodockCore

/// A session's current step under its row: a small tinted mark, the tool's name in its
/// colour and what it works on. Spec: `2026-12-03-live-step-design.md`, section 2.
struct AgentStepLine: View {
    let step: AgentStep
    let tool: AgentTool

    static let height: CGFloat = 16

    private var color: Color { AgentPalette.step(step.kind, tool: tool) }

    private var mark: String {
        switch step.kind {
        case .edit: "✎"
        case .command: "$"
        case .read: "◱"
        case .search: "⌕"
        case .agent: "✦"
        case .web: "◎"
        case .thinking: "…"
        case .other: "•"
        }
    }

    var body: some View {
        HStack(spacing: 7) {
            Text(mark)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 15, height: 15)
                .background(color.opacity(0.16), in: RoundedRectangle(cornerRadius: 4.5, style: .continuous))
            Text(step.name)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(color)
                .lineLimit(1)
                .fixedSize()
            if !step.detail.isEmpty {
                Text(step.detail)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.72))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .frame(height: Self.height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(step.detail.isEmpty ? step.name : "\(step.name) \(step.detail)")
    }
}

/// The model and effort chips: in the header for one session, in its row for several.
struct AgentModelChips: View {
    let insight: AgentInsight
    /// In a row the chips drop the effort's word and keep its bars.
    var compact = false

    var body: some View {
        HStack(spacing: 5) {
            if let model = insight.model {
                chip { Text(model.displayName) }
            }
            if let effort = insight.effort {
                chip {
                    HStack(spacing: 4) {
                        EffortBars(level: effort.level)
                        if !compact { Text(effort.rawValue) }
                    }
                }
                .accessibilityLabel("Effort \(effort.rawValue)")
            }
        }
    }

    private func chip(@ViewBuilder _ content: () -> some View) -> some View {
        content()
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(.white.opacity(0.75))
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 6)
            .frame(height: 16)
            .overlay {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(.white.opacity(0.15), lineWidth: 1)
            }
    }
}

/// Five rising bars, as many lit as the effort's level (1 low … 5 max).
struct EffortBars: View {
    let level: Int

    var body: some View {
        HStack(alignment: .bottom, spacing: 0.8) {
            ForEach(0..<5, id: \.self) { index in
                RoundedRectangle(cornerRadius: 0.5)
                    .fill(index < level ? AgentPalette.step(.edit, tool: .claudeCode) : .white.opacity(0.22))
                    .frame(width: 1.5, height: 2 + CGFloat(index) * 1.4)
            }
        }
        .frame(height: 8, alignment: .bottom)
        .accessibilityHidden(true)
    }
}

/// The open island's free rim as a meter of the context window: a faint track, filled from
/// one end in the pet's colours as far as the window is used. Near the limit its far end
/// takes the compaction purple. While the session works, a soft light shines from the filled
/// rim into the island, like the working light under the collapsed island: its colours flow
/// and it breathes (`RimAurora`, played by Core Animation). Spec:
/// `2026-12-03-live-step-design.md`, section 2.
struct ContextRim: View {
    let use: AgentContextUse
    let tool: AgentTool
    let radii: IslandCornerRadii
    let dockedEdges: Set<ScreenEdge>
    /// The session works: the inner light is lit.
    var isWorking = true

    static let lineWidth: CGFloat = 2
    /// The inner light's bands, as stroke widths at a stretch of 1: half of each falls
    /// inside, so it reaches 14 pt in. Laid over each other, each adding `glowStep`, they
    /// make a light strongest at the rim that falls off evenly. No blur: a filter is costly
    /// and renders do not draw it.
    static let glowWidths: [CGFloat] = [4, 8, 12, 16, 20, 24, 28]
    static let glowStep = 0.035
    /// The light's motion, calmer than the working light's: on a side edge the colours
    /// change all along it at once, so a quick flow or a deep breath reads as blinking.
    static let flowPeriod: TimeInterval = 9
    static let breathPeriod: TimeInterval = 4.8
    /// The light's strength and reach over a breath: lowest at its start, highest halfway.
    static func strength(at time: TimeInterval) -> Double { 0.8 + 0.2 * breath(at: time) }
    static func stretch(at time: TimeInterval) -> Double { 0.85 + 0.3 * breath(at: time) }
    private static func breath(at time: TimeInterval) -> Double {
        0.5 - 0.5 * cos(2 * .pi * time / breathPeriod)
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.contextRimFrozenAt) private var frozenAt

    var body: some View {
        let outline = RimOutline(radii: radii, dockedEdges: dockedEdges, inset: Self.lineWidth / 2)
        ZStack {
            if isWorking {
                glow(outline)
                    .transition(.opacity.animation(.easeInOut(duration: WorkingAurora.fade)))
            }
            outline.stroke(.white.opacity(0.09), lineWidth: Self.lineWidth)
            // The outline runs from its far end round to its near one; the fill starts at
            // the near end (at the notch: the top left) by trimming from the back.
            outline
                .trim(from: 1 - use.fraction, to: 1)
                .stroke(fill, style: StrokeStyle(lineWidth: Self.lineWidth, lineCap: .round))
                .animation(reduceMotion ? nil : .easeOut(duration: 0.4), value: use.fraction)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func glow(_ outline: RimOutline) -> some View {
        if frozenAt == nil, !reduceMotion {
            RimAurora(
                colors: AgentPalette.aurora(for: tool).map { NSColor($0).cgColor },
                radii: radii, dockedEdges: dockedEdges, fraction: use.fraction)
        } else {
            // One moment, drawn once: for renders, and still under Reduce Motion.
            let time = frozenAt ?? 0
            let stretch = frozenAt == nil ? 1 : Self.stretch(at: time)
            let strength = frozenAt == nil ? WorkingAurora.stillGlow : Self.strength(at: time)
            let flow = (time / Self.flowPeriod).truncatingRemainder(dividingBy: 1)
            ZStack {
                ForEach(Self.glowWidths, id: \.self) { width in
                    outline
                        .trim(from: 1 - use.fraction, to: 1)
                        .stroke(
                            LinearGradient(
                                colors: WorkingAuroraLight.run(AgentPalette.aurora(for: tool)),
                                startPoint: UnitPoint(x: flow - 1, y: 0.5), endPoint: UnitPoint(x: flow + 1, y: 0.5)),
                            style: StrokeStyle(lineWidth: width * stretch, lineCap: .round))
                        .opacity(Self.glowStep)
                }
            }
            .opacity(strength)
        }
    }

    private var fill: LinearGradient {
        var colors = [0.0, 0.5, 1.0].map { AgentPalette.tint(for: tool, across: $0) }
        if use.isNearLimit { colors[2] = AgentPalette.compacting }
        return LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing)
    }
}

extension EnvironmentValues {
    /// Draws the context rim's light as it is this many seconds in and never moves; renders
    /// set it, since they cannot draw layer animations.
    @Entry var contextRimFrozenAt: TimeInterval?
}

/// The island's outline where it is free of the screen, as an open line inside it.
private struct RimOutline: Shape {
    let radii: IslandCornerRadii
    let dockedEdges: Set<ScreenEdge>
    let inset: CGFloat

    func path(in rect: CGRect) -> Path {
        Path(Self.cgPath(in: rect, radii: radii, dockedEdges: dockedEdges, inset: inset))
    }

    /// The same line for a layer; origin top left, y down.
    static func cgPath(
        in rect: CGRect, radii: IslandCornerRadii, dockedEdges: Set<ScreenEdge>, inset: CGFloat
    ) -> CGPath {
        func inner(_ radius: CGFloat) -> CGFloat { max(radius - inset, 0) }
        return TrackGlowOutline.island(
            in: rect.insetBy(dx: inset, dy: inset),
            radii: IslandCornerRadii(
                topLeading: inner(radii.topLeading), topTrailing: inner(radii.topTrailing),
                bottomLeading: inner(radii.bottomLeading), bottomTrailing: inner(radii.bottomTrailing)),
            dockedEdges: dockedEdges)
    }
}

/// The live inner light. A sheet of the working light's colours, twice the island wide,
/// slides by one width again and again (`WorkingAurora.flowPeriod`); it shows through a mask
/// of widening bands along the filled rim, whose strength and reach breathe
/// (`WorkingAurora.breathPeriod`). The render server plays all of it.
private struct RimAurora: NSViewRepresentable {
    let colors: [CGColor]
    let radii: IslandCornerRadii
    let dockedEdges: Set<ScreenEdge>
    let fraction: Double

    func makeNSView(context: Context) -> AuroraRimView { AuroraRimView() }

    func updateNSView(_ view: AuroraRimView, context: Context) {
        view.configure(colors: colors, radii: radii, dockedEdges: dockedEdges, fraction: fraction)
    }

    static func dismantleNSView(_ view: AuroraRimView, coordinator: ()) {
        view.stop()
    }

    final class AuroraRimView: NSView {
        private let sheet = CALayer()
        private let run = CAGradientLayer()
        /// The mask: the bands, breathing together.
        private let shape = CALayer()
        private let bands: [CAShapeLayer] = ContextRim.glowWidths.map { _ in CAShapeLayer() }
        private var radii = IslandCornerRadii(topLeading: 0, topTrailing: 0, bottomLeading: 0, bottomTrailing: 0)
        private var dockedEdges: Set<ScreenEdge> = []
        private var fraction = 0.0
        /// The width the slide was made for.
        private var playedWidth: CGFloat = 0
        /// The size the bands were laid out for.
        private var laidOut: CGSize = .zero

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            run.startPoint = CGPoint(x: 0, y: 0.5)
            run.endPoint = CGPoint(x: 1, y: 0.5)
            run.anchorPoint = .zero
            for band in bands {
                band.fillColor = nil
                band.strokeColor = NSColor.white.withAlphaComponent(ContextRim.glowStep).cgColor
                band.lineCap = .round
                band.lineJoin = .round
                shape.addSublayer(band)
            }
            sheet.masksToBounds = true
            sheet.addSublayer(run)
            sheet.mask = shape
            layer?.addSublayer(sheet)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("not used") }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func configure(colors: [CGColor], radii: IslandCornerRadii, dockedEdges: Set<ScreenEdge>, fraction: Double) {
            let reshaped = radii != self.radii || dockedEdges != self.dockedEdges
            self.radii = radii
            self.dockedEdges = dockedEdges
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            run.colors = WorkingAuroraLight.run(colors)
            CATransaction.commit()
            if fraction != self.fraction {
                self.fraction = fraction
                // The light follows the fill as the line does, over the same time.
                CATransaction.begin()
                CATransaction.setAnimationDuration(0.4)
                CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
                for band in bands { band.strokeStart = 1 - fraction }
                CATransaction.commit()
            }
            if reshaped {
                laidOut = .zero
                needsLayout = true
            }
            play()
        }

        func stop() {
            run.removeAllAnimations()
            shape.removeAllAnimations()
            bands.forEach { $0.removeAllAnimations() }
            playedWidth = 0
        }

        override func layout() {
            super.layout()
            guard bounds.size != laidOut else { return }
            laidOut = bounds.size
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            sheet.frame = bounds
            shape.frame = bounds
            run.bounds = CGRect(x: 0, y: 0, width: 2 * bounds.width, height: bounds.height)
            run.position = CGPoint(x: -bounds.width, y: 0)
            // The outline runs down from the top left; the layers here run up from the
            // bottom left (AppKit keeps a view's own layer unflipped), so it is turned over.
            var flip = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: bounds.height)
            let path = RimOutline.cgPath(
                in: CGRect(origin: .zero, size: bounds.size), radii: radii, dockedEdges: dockedEdges,
                inset: ContextRim.lineWidth / 2
            ).copy(using: &flip)
            for (band, width) in zip(bands, ContextRim.glowWidths) {
                band.frame = bounds
                band.path = path
                band.lineWidth = width
                band.strokeStart = 1 - fraction
                band.strokeEnd = 1
            }
            CATransaction.commit()
            // A new size needs a new slide and new breaths.
            stop()
            play()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil { stop() } else { play() }
        }

        private func play() {
            let width = bounds.width
            guard window != nil, width > 0, playedWidth != width else { return }
            playedWidth = width
            let slide = CABasicAnimation(keyPath: "position.x")
            slide.fromValue = -width
            slide.toValue = 0
            slide.duration = ContextRim.flowPeriod
            slide.repeatCount = .infinity
            slide.timingFunction = CAMediaTimingFunction(name: .linear)
            slide.beginTime = SharedClock.begin(in: run)
            slide.isRemovedOnCompletion = false
            run.add(slide, forKey: "flow")
            let begin = SharedClock.begin(in: shape)
            shape.add(
                CAKeyframeAnimation.repeating(
                    "opacity", period: ContextRim.breathPeriod, begin: begin, value: ContextRim.strength),
                forKey: "breath")
            for (band, base) in zip(bands, ContextRim.glowWidths) {
                band.add(
                    CAKeyframeAnimation.repeating(
                        "lineWidth", period: ContextRim.breathPeriod, begin: SharedClock.begin(in: band),
                        value: { Double(base) * ContextRim.stretch(at: $0) }),
                    forKey: "stretch")
            }
        }
    }
}

/// A row's own context meter when several sessions share the list: a thin line under its
/// text, filled as far as the window is used.
struct ContextLine: View {
    let use: AgentContextUse
    let tool: AgentTool

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.09))
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [
                                AgentPalette.tint(for: tool, across: 0),
                                use.isNearLimit ? AgentPalette.compacting : AgentPalette.tint(for: tool, across: 1),
                            ],
                            startPoint: .leading, endPoint: .trailing))
                    .frame(width: proxy.size.width * use.fraction)
            }
        }
        .frame(height: 1.5)
        .accessibilityHidden(true)
    }
}
