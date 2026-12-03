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
/// takes the compaction purple. It changes only when a scan brings a new count.
struct ContextRim: View {
    let use: AgentContextUse
    let tool: AgentTool
    let radii: IslandCornerRadii
    let dockedEdges: Set<ScreenEdge>

    static let lineWidth: CGFloat = 2
    /// The inner light's bands, as stroke widths: half of each falls inside, so it reaches
    /// 14 pt in. Each adds `glowStep`, so the light at the rim is about 0.2 and falls off
    /// evenly.
    static let glowWidths: [CGFloat] = [4, 8, 12, 16, 20, 24, 28]
    static let glowStep = 0.03

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let outline = RimOutline(radii: radii, dockedEdges: dockedEdges, inset: Self.lineWidth / 2)
        ZStack {
            // A faint light from the filled rim into the island: bands of growing width laid
            // over each other, so it is strongest at the rim and fades inward. The island's
            // clip cuts off the half that would fall outside. No blur: a filter is costly
            // and renders do not draw it. Nothing about it moves at rest.
            ForEach(Self.glowWidths, id: \.self) { width in
                outline
                    .trim(from: 1 - use.fraction, to: 1)
                    .stroke(fill, style: StrokeStyle(lineWidth: width, lineCap: .round))
                    .opacity(Self.glowStep)
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.4), value: use.fraction)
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

    private var fill: LinearGradient {
        var colors = [0.0, 0.5, 1.0].map { AgentPalette.tint(for: tool, across: $0) }
        if use.isNearLimit { colors[2] = AgentPalette.compacting }
        return LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing)
    }
}

/// The island's outline where it is free of the screen, as an open line inside it.
private struct RimOutline: Shape {
    let radii: IslandCornerRadii
    let dockedEdges: Set<ScreenEdge>
    let inset: CGFloat

    func path(in rect: CGRect) -> Path {
        func inner(_ radius: CGFloat) -> CGFloat { max(radius - inset, 0) }
        return Path(
            TrackGlowOutline.island(
                in: rect.insetBy(dx: inset, dy: inset),
                radii: IslandCornerRadii(
                    topLeading: inner(radii.topLeading), topTrailing: inner(radii.topTrailing),
                    bottomLeading: inner(radii.bottomLeading), bottomTrailing: inner(radii.bottomTrailing)),
                dockedEdges: dockedEdges))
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
