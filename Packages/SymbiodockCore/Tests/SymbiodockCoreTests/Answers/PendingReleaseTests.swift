import Foundation
import Testing
@testable import SymbiodockCore

struct PendingReleaseTests {
    private let now = Date(timeIntervalSince1970: 1_000_000)
    private let claudeID = "00000000-0000-4000-8000-000000000001"

    private func pending(
        _ source: HookSource, sessionID: String = "", cwd: String = "/Users/me/project", age: TimeInterval = 5
    ) -> PendingRelease.Pending {
        PendingRelease.Pending(
            id: UUID(), source: source, sessionID: sessionID, cwd: cwd, received: now.addingTimeInterval(-age))
    }

    private func claude(_ activity: AgentActivity, sessionID: String? = nil) -> AgentSession {
        AgentSession(
            id: "claudeCode:42", tool: .claudeCode, title: "project", projectPath: "/Users/me/project",
            activity: activity, since: now, pid: 42, toolSessionID: sessionID ?? claudeID)
    }

    private func codex(cwd: String = "/Users/me/project") -> AgentSession {
        AgentSession(
            id: "codex:t1", tool: .codex, title: "project", projectPath: cwd,
            activity: .working, since: now, pid: 7)
    }

    @Test func keepsAClaudeQuestionWhileItsSessionWaits() {
        let item = pending(.claude, sessionID: claudeID)
        let sessions = [claude(.needsInput(prompt: nil))]
        #expect(PendingRelease.toRelease([item], sessions: sessions, now: now).isEmpty)
    }

    @Test func releasesAClaudeQuestionOnceItsSessionStopsWaiting() {
        let item = pending(.claude, sessionID: claudeID)
        #expect(PendingRelease.toRelease([item], sessions: [claude(.working)], now: now) == [item.id])
        #expect(PendingRelease.toRelease([item], sessions: [claude(.idle)], now: now) == [item.id])
    }

    @Test func releasesAClaudeQuestionWhoseSessionIsGone() {
        let item = pending(.claude, sessionID: claudeID)
        #expect(PendingRelease.toRelease([item], sessions: [], now: now) == [item.id])
        // Another session waiting does not keep it.
        let other = claude(.needsInput(prompt: nil), sessionID: "other")
        #expect(PendingRelease.toRelease([item], sessions: [other], now: now) == [item.id])
    }

    @Test func keepsAYoungQuestionWhateverTheSessionsSay() {
        let young = pending(.claude, sessionID: claudeID, age: 1.5)
        #expect(PendingRelease.toRelease([young], sessions: [claude(.working)], now: now).isEmpty)
        let codexYoung = pending(.codex, age: 0)
        #expect(PendingRelease.toRelease([codexYoung], sessions: [], now: now).isEmpty)
        let edge = pending(.claude, sessionID: claudeID, age: PendingRelease.grace)
        #expect(PendingRelease.toRelease([edge], sessions: [], now: now) == [edge.id])
    }

    @Test func keepsACodexQuestionWhileACodexSessionIsInItsFolder() {
        let item = pending(.codex, cwd: "/Users/me/project/")
        #expect(PendingRelease.toRelease([item], sessions: [codex()], now: now).isEmpty)
        #expect(PendingRelease.toRelease([item], sessions: [codex(cwd: "/Users/me/other")], now: now) == [item.id])
        // A Claude Code session in the same folder is not the one that asked.
        #expect(PendingRelease.toRelease([item], sessions: [claude(.needsInput(prompt: nil))], now: now) == [item.id])
    }

    @Test func anEmptySessionIDNeverMatches() {
        let session = claude(.needsInput(prompt: nil), sessionID: "")
        #expect(!PendingRelease.matches(session, source: .claude, sessionID: "", cwd: ""))
        let item = pending(.claude, sessionID: "")
        #expect(PendingRelease.toRelease([item], sessions: [session], now: now) == [item.id])
    }

    @Test func releasesOnlyTheQuestionsThatAreDone() {
        let waiting = pending(.claude, sessionID: claudeID)
        let gone = pending(.claude, sessionID: "gone")
        let sessions = [claude(.needsInput(prompt: "Allow?"))]
        #expect(PendingRelease.toRelease([waiting, gone], sessions: sessions, now: now) == [gone.id])
    }
}
