import SwiftUI
import SymbiodockCore

/// Where the header's parts go. At the notch the camera housing sits in the middle of the
/// band, so the tab strip is left of it and the summary right of it.
struct ExpandedHeaderMetrics: Equatable {
    var height: CGFloat
    var leading: CGFloat
    /// Width hidden by the camera housing; 0 away from the notch.
    var gap: CGFloat
    var trailing: CGFloat
}

/// The open island: a header band with the tabs, and the selected tab below it.
struct ExpandedIsland: View {
    /// Height of the header band where there is no notch to give it one.
    static let dockedBandHeight: CGFloat = 26

    let state: IslandState
    let metrics: ExpandedHeaderMetrics
    let onCommand: (PlaybackCommand, NowPlayingOrigin) -> Void
    var onVolume: (VolumeRequest) -> Void = { _ in }
    let onOpenSession: (AgentSession) -> Void
    var previews: FilePreviews?
    var onFile: (FileRequest) -> Void = { _ in }
    /// The island's corners and the edges it rests against, for the context rim. At the
    /// notch by default.
    var radii = IslandCornerRadii(
        topLeading: 0, topTrailing: 0,
        bottomLeading: IslandLayout.expandedCornerRadius, bottomTrailing: IslandLayout.expandedCornerRadius)
    var dockedEdges: Set<ScreenEdge> = [.top]

    /// The only session on the Agents tab, while that tab shows; its model, effort and
    /// context take the header and the rim.
    private var soleSession: AgentSession? {
        guard state.selectedTab == .agents, state.board.rows.count == 1 else { return nil }
        return state.board.rows[0].session
    }

    var body: some View {
        ZStack(alignment: .top) {
            Group {
                switch state.selectedTab {
                case .media:
                    ExpandedContent(
                        slots: state.mediaSlots, topInset: metrics.height, onCommand: onCommand,
                        volumes: state.volumes, onVolume: onVolume)
                case .agents:
                    AgentsContent(
                        rows: state.board.rows, topInset: metrics.height, onOpen: onOpenSession)
                case .system:
                    SystemContent(
                        snapshot: state.system, history: state.networkHistory,
                        devices: state.lanDevices, scan: state.lanScan, canScan: state.canScanLAN,
                        topInset: metrics.height, onScan: { state.requestLANScan() })
                case .files:
                    FilesContent(
                        shelf: state.shelf, conversions: state.conversions,
                        notice: state.shelfNotice, isDropTarget: state.isFileDragHovering,
                        dropStack: state.fileDropTarget, setsApart: state.fileDragSetsApart,
                        hover: state.hoveredFile,
                        topInset: metrics.height, previews: previews,
                        onSelect: { state.selectShelfItems($0) }, onRequest: onFile)
                }
            }
            .transition(.opacity)
            if let session = soleSession, let context = session.insight?.context {
                ContextRim(
                    use: context, tool: session.tool, radii: radii, dockedEdges: dockedEdges,
                    isWorking: state.board.rows[0].state == .working)
                    .transition(.opacity)
            }
            header
        }
        .animation(.easeOut(duration: 0.15), value: state.selectedTab)
    }

    private var header: some View {
        HStack(spacing: 0) {
            TabStrip(
                order: state.tabOrder, selected: state.selectedTab,
                attention: state.board.attention,
                hasUnseenFinish: state.board.hasUnseenFinish
            ) { tab in
                state.selectTab(tab)
            }
            .padding(.leading, 14)
            .frame(width: metrics.leading, alignment: .leading)

            Color.clear.frame(width: metrics.gap)

            // The summary can be absent; the column keeps its width regardless.
            Color.clear
                .frame(width: metrics.trailing)
                .overlay(alignment: .trailing) {
                    summary.padding(.trailing, 14)
                }
        }
        .frame(height: metrics.height)
    }

    @ViewBuilder
    private var summary: some View {
        if state.selectedTab == .files, !state.shelf.isEmpty {
            Text(state.shelf.count == 1 ? "1 item" : "\(state.shelf.count) items")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.5))
                .lineLimit(1)
        } else if state.selectedTab == .system, !state.lanDevices.isEmpty {
            Text(LANLabels.count(state.lanDevices.count))
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundStyle(.white.opacity(0.5))
                .lineLimit(1)
        } else if let insight = soleSession?.insight, insight.model != nil || insight.effort != nil {
            // One session: its row already says what it does; the header says what it runs on.
            AgentModelChips(insight: insight)
        } else if state.selectedTab == .agents,
           let text = AgentLabels.summary(
               needsInput: state.board.needsInputCount, working: state.board.workingCount) {
            Text(text)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.5))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }
}
