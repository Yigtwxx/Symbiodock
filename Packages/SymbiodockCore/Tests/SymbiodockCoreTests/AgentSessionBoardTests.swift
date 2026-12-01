import Foundation
import Testing
@testable import SymbiodockCore

struct AgentSessionBoardTests {
    private let base = Date(timeIntervalSince1970: 1_000_000)

    private func session(
        _ id: String, _ activity: AgentActivity, since offset: TimeInterval = 0,
        subagents: [AgentSubagent] = []
    ) -> AgentSession {
        AgentSession(
            id: id, tool: .claudeCode, title: id, projectPath: "/work/\(id)",
            activity: activity, since: base.addingTimeInterval(offset), pid: nil,
            subagents: subagents)
    }

    private func sub(_ id: String, finished: Bool = false, at offset: TimeInterval) -> AgentSubagent {
        AgentSubagent(id: id, title: id, isFinished: finished, since: base.addingTimeInterval(offset))
    }

    private func branchIDs(_ board: AgentSessionBoard) -> [String] {
        (board.rows.first?.branches ?? []).map { line in
            switch line {
            case .subagent(let subagent): subagent.id
            case .more(let count): "+\(count)"
            }
        }
    }

    @Test func aSessionWithAHookQuestionNeedsInput() {
        var board = AgentSessionBoard()
        board.update([session("work", .working, since: 20), session("hooked", .idle, since: 10)])
        board.setAsking(["hooked"])
        #expect(board.rows.map(\.id) == ["hooked", "work"])
        #expect(board.rows.first?.state == .needsInput(prompt: nil))
        #expect(board.attention == .needsInput)
        #expect(board.lead?.id == "hooked")
        // A later scan keeps it asking, and keeps a prompt the session file read.
        board.update([session("work", .working, since: 20), session("hooked", .needsInput(prompt: "Go?"), since: 10)])
        #expect(board.rows.first?.state == .needsInput(prompt: "Go?"))
        // Answered: back to what the session file says.
        board.update([session("work", .working, since: 20), session("hooked", .working, since: 10)])
        board.setAsking([])
        #expect(board.attention == .none)
        #expect(board.rows.allSatisfy { $0.state == .working })
    }

    @Test func startsEmptyAndQuiet() {
        let board = AgentSessionBoard()
        #expect(board.rows.isEmpty)
        #expect(board.attention == .none)
        #expect(board.lead == nil)
        #expect(!board.hasFace)
    }

    @Test func sortsByUrgencyThenByMostRecent() {
        var board = AgentSessionBoard()
        board.update([
            session("idle", .idle),
            session("running", .running),
            session("old-work", .working, since: 10),
            session("new-work", .working, since: 20),
            session("ask", .needsInput(prompt: "Go on?")),
        ])
        #expect(board.rows.map(\.id) == ["ask", "new-work", "old-work", "running", "idle"])
        #expect(board.lead?.id == "ask")
        #expect(board.attention == .needsInput)
        #expect(board.needsInputCount == 1)
        #expect(board.workingCount == 2)
    }

    @Test func aSessionSeenWorkingThenIdleIsFinished() {
        var board = AgentSessionBoard()
        board.update([session("a", .working)])
        board.update([session("a", .idle, since: 5)])
        #expect(board.rows.map(\.state) == [.finished])
        #expect(board.attention == .finished)
        #expect(board.hasFace)
    }

    @Test func aSessionAlreadyIdleAtFirstSightIsNotFinished() {
        var board = AgentSessionBoard()
        board.update([session("a", .idle)])
        #expect(board.rows.map(\.state) == [.idle])
        #expect(board.attention == .none)
        #expect(!board.hasFace)
    }

    @Test func answeringAQuestionAndStoppingAlsoCountsAsFinished() {
        var board = AgentSessionBoard()
        board.update([session("a", .needsInput(prompt: nil))])
        board.update([session("a", .idle)])
        #expect(board.rows.map(\.state) == [.finished])
    }

    @Test func markSeenClearsFinishedMarks() {
        var board = AgentSessionBoard()
        board.update([session("a", .working)])
        board.update([session("a", .idle)])
        board.markSeen()
        #expect(board.rows.map(\.state) == [.idle])
        #expect(board.attention == .none)
        // It stays cleared on the next identical update.
        board.update([session("a", .idle)])
        #expect(board.rows.map(\.state) == [.idle])
    }

    @Test func workingAgainDropsTheFinishedMark() {
        var board = AgentSessionBoard()
        board.update([session("a", .working)])
        board.update([session("a", .idle)])
        board.update([session("a", .working)])
        #expect(board.rows.map(\.state) == [.working])
        #expect(board.attention == .none)
    }

    @Test func aSessionThatDisappearsLeavesNoMark() {
        var board = AgentSessionBoard()
        board.update([session("a", .working)])
        board.update([session("a", .idle)])
        board.update([])
        board.update([session("a", .idle)])
        #expect(board.rows.map(\.state) == [.idle])
    }

    @Test func idleAndRunningSessionsGiveNoFace() {
        var board = AgentSessionBoard()
        board.update([session("a", .idle), session("b", .running)])
        #expect(board.lead == nil)
        #expect(!board.hasFace)
        #expect(board.rows.count == 2)
    }

    @Test func duplicateIDsKeepTheFirst() {
        var board = AgentSessionBoard()
        board.update([session("a", .working), session("a", .idle)])
        #expect(board.rows.map(\.state) == [.working])
    }

    @Test func needsInputWinsOverFinishedAsTheAttentionRow() {
        var board = AgentSessionBoard()
        board.update([session("done", .working), session("ask", .working, since: 5)])
        board.update([session("done", .idle), session("ask", .needsInput(prompt: nil), since: 5)])
        #expect(board.rows.map(\.state) == [.needsInput(prompt: nil), .finished])
        #expect(board.attentionRow?.id == "ask")
    }

    @Test func anUnsettledFinishLeadsBeforeAWorkingOne() {
        var board = AgentSessionBoard()
        board.update([session("done", .working), session("busy", .working, since: 5)])
        board.update([session("done", .idle), session("busy", .working, since: 5)])
        #expect(board.rows.map(\.id) == ["done", "busy"])
        #expect(board.lead?.id == "done")
        #expect(board.attention == .finished)
        #expect(board.attentionRow?.id == "done")
        #expect(board.attentionRow?.state == .finished)
    }

    @Test func aSettledFinishStepsBehindTheWorkingOnes() {
        var board = AgentSessionBoard()
        board.update([session("done", .working), session("busy", .working, since: 5)])
        board.update([session("done", .idle), session("busy", .working, since: 5)])
        board.settle("done")
        #expect(board.rows.map(\.id) == ["busy", "done"])
        #expect(board.lead?.id == "busy")
        #expect(board.attention == .none)
        #expect(board.attentionRow == nil)
    }

    @Test func aSettledFinishStaysDoneButNoLongerSpeaks() {
        var board = AgentSessionBoard()
        board.update([session("a", .working)])
        board.update([session("a", .idle, since: 5)])
        board.settle("a")
        #expect(board.rows.map(\.state) == [.finished])
        #expect(board.rows.first?.isSettled == true)
        #expect(board.lead == nil)
        #expect(board.attention == .none)
        #expect(!board.hasFace)
    }

    @Test func settlingWhatIsNotFinishedDoesNothing() {
        var board = AgentSessionBoard()
        board.update([session("a", .working)])
        let before = board
        board.settle("a")
        board.settle("nobody")
        #expect(board == before)
    }

    @Test func anUnseenFinishLastsUntilMarkSeen() {
        var board = AgentSessionBoard()
        board.update([session("a", .working)])
        #expect(!board.hasUnseenFinish)
        board.update([session("a", .idle, since: 5)])
        #expect(board.hasUnseenFinish)
        board.settle("a")
        #expect(board.hasUnseenFinish)
        board.markSeen()
        #expect(!board.hasUnseenFinish)
    }

    @Test func markSeenForgetsSettledFinishes() {
        var board = AgentSessionBoard()
        board.update([session("a", .working)])
        board.update([session("a", .idle, since: 5)])
        board.settle("a")
        board.markSeen()
        #expect(board.rows.map(\.state) == [.idle])
        #expect(board.rows.first?.isSettled == false)
    }

    @Test func workingAgainForgetsTheSettledMark() {
        var board = AgentSessionBoard()
        board.update([session("a", .working)])
        board.update([session("a", .idle, since: 5)])
        board.settle("a")
        board.update([session("a", .working, since: 9)])
        board.update([session("a", .idle, since: 12)])
        #expect(board.rows.map(\.state) == [.finished])
        #expect(board.rows.first?.isSettled == false)
        #expect(board.lead?.id == "a")
    }

    @Test func finishesSettleOneAfterAnother() {
        var board = AgentSessionBoard()
        board.update([session("a", .working), session("b", .working)])
        board.update([session("a", .idle, since: 5), session("b", .idle, since: 9)])
        #expect(board.attentionRow?.id == "b")
        board.settle("b")
        #expect(board.attentionRow?.id == "a")
        board.settle("a")
        #expect(board.attentionRow == nil)
        #expect(board.rows.map(\.state) == [.finished, .finished])
    }

    @Test func aFinishOutranksACompaction() {
        var board = AgentSessionBoard()
        board.update([session("a", .working), session("c", .compacting)])
        board.update([session("a", .idle, since: 5), session("c", .compacting)])
        #expect(board.lead?.id == "a")
        board.settle("a")
        #expect(board.lead?.id == "c")
    }

    @Test func noAttentionRowWhenNothingWantsAttention() {
        var board = AgentSessionBoard()
        #expect(board.attentionRow == nil)
        board.update([session("busy", .working), session("open", .running), session("idle", .idle)])
        #expect(board.attention == .none)
        #expect(board.attentionRow == nil)
    }

    @Test func equalInputsGiveEqualBoards() {
        var first = AgentSessionBoard()
        var second = AgentSessionBoard()
        first.update([session("a", .working), session("b", .idle)])
        second.update([session("b", .idle), session("a", .working)])
        #expect(first == second)
    }

    @Test func projectNameIsTheLastPathComponent() {
        #expect(session("a", .idle).projectName == "a")
        let bare = AgentSession(
            id: "x", tool: .codex, title: "x", projectPath: nil, activity: .idle,
            since: base, pid: nil)
        #expect(bare.projectName == nil)
    }

    @Test func theSpokespersonIsTheLeadOrElseTheFirstRow() {
        var board = AgentSessionBoard()
        #expect(board.spokesperson == nil)
        board.update([session("idle", .idle), session("running", .running)])
        #expect(board.lead == nil)
        #expect(board.spokesperson?.id == board.rows.first?.id)
        board.update([session("idle", .idle), session("work", .working)])
        #expect(board.spokesperson?.id == "work")
        #expect(board.spokesperson?.id == board.lead?.id)
    }

    @Test func theTurnStartSurvivesAQuestion() {
        let done = sub("done", finished: true, at: 5)
        var board = AgentSessionBoard()
        board.update([session("a", .working, since: 0, subagents: [done])])
        #expect(branchIDs(board) == ["done"])
        board.update([session("a", .needsInput(prompt: nil), since: 10, subagents: [done])])
        #expect(branchIDs(board) == ["done"])
        board.update([session("a", .working, since: 20, subagents: [done])])
        #expect(branchIDs(board) == ["done"])
    }

    @Test func subagentsFinishedBeforeTheTurnAreLeftOut() {
        var board = AgentSessionBoard()
        board.update([
            session("a", .working, since: 10, subagents: [
                sub("early", finished: true, at: -5), sub("late", finished: true, at: 12),
            ]),
        ])
        #expect(branchIDs(board) == ["late"])
    }

    @Test func aBackgroundSubagentThatEndedWhileIdleShowsDoneInTheTurnItStarts() {
        var board = AgentSessionBoard()
        board.update([session("a", .idle, since: 0, subagents: [sub("bg", at: 1)])])
        board.update([session("a", .working, since: 32, subagents: [sub("bg", finished: true, at: 30)])])
        #expect(branchIDs(board) == ["bg"])
    }

    @Test func finishedSubagentsGoWhenTheParentIdles() {
        let done = sub("done", finished: true, at: 5)
        var board = AgentSessionBoard()
        board.update([session("a", .working, since: 0, subagents: [done])])
        board.update([session("a", .idle, since: 30, subagents: [done])])
        #expect(board.rows.map(\.state) == [.finished])
        #expect(branchIDs(board).isEmpty)
    }

    @Test func aNewTurnStartsAfresh() {
        let done = sub("done", finished: true, at: 5)
        var board = AgentSessionBoard()
        board.update([session("a", .working, since: 0, subagents: [done])])
        board.update([session("a", .idle, since: 30, subagents: [done])])
        board.update([session("a", .working, since: 100, subagents: [done])])
        #expect(branchIDs(board).isEmpty)
    }

    @Test func aBackgroundSubagentShowsUnderAnIdleParent() {
        var board = AgentSessionBoard()
        board.update([session("a", .idle, since: 0, subagents: [sub("w", at: 3)])])
        #expect(branchIDs(board) == ["w"])
    }

    @Test func markSeenKeepsTheBranches() {
        var board = AgentSessionBoard()
        board.update([session("a", .working, subagents: [sub("w", at: 1)])])
        board.update([session("a", .idle, since: 5, subagents: [sub("w", at: 1)])])
        board.markSeen()
        #expect(branchIDs(board) == ["w"])
    }

    @Test func aCompactingSessionLeadsLikeAWorkingOne() {
        var board = AgentSessionBoard()
        board.update([session("idle", .idle), session("c", .compacting)])
        #expect(board.rows.map(\.id) == ["c", "idle"])
        #expect(board.lead?.id == "c")
        #expect(board.lead?.state == .compacting)
        #expect(board.hasFace)
        #expect(board.attention == .none)
    }

    @Test func aCompactionThatEndsIsNotAFinish() {
        var board = AgentSessionBoard()
        board.update([session("c", .compacting)])
        board.update([session("c", .idle, since: 5)])
        #expect(board.rows.map(\.state) == [.idle])
        #expect(board.attention == .none)
    }

    @Test func aCompactionSeenLateAfterWorkingIsNotAFinish() {
        // The first scans of a compaction show it as working (spec 5.1).
        var board = AgentSessionBoard()
        board.update([session("c", .working)])
        board.update([session("c", .compacting, since: 3)])
        board.update([session("c", .idle, since: 5)])
        #expect(board.rows.map(\.state) == [.idle])
    }

    @Test func compactingClearsAFinish() {
        var board = AgentSessionBoard()
        board.update([session("c", .working)])
        board.update([session("c", .idle, since: 5)])
        #expect(board.rows.map(\.state) == [.finished])
        board.update([session("c", .compacting, since: 9)])
        #expect(board.rows.map(\.state) == [.compacting])
        board.update([session("c", .idle, since: 12)])
        #expect(board.rows.map(\.state) == [.idle])
    }

    @Test func aMessageQueuedDuringACompactionFinishesNormally() {
        var board = AgentSessionBoard()
        board.update([session("c", .compacting)])
        board.update([session("c", .working, since: 5)])
        board.update([session("c", .idle, since: 9)])
        #expect(board.rows.map(\.state) == [.finished])
    }
}
