import Foundation

/// When a pending hook question is no longer the island's to answer.
///
/// Answering in the terminal does not end the hook (spec §6): the tool applies the answer
/// and leaves the hook running. So the island lets go of a question once its session shows
/// it is no longer asking.
public enum PendingRelease {
    /// What the rule needs to know about one pending question.
    public struct Pending: Sendable, Equatable {
        public let id: UUID
        public let source: HookSource
        public let sessionID: String
        public let cwd: String
        public let received: Date

        public init(id: UUID, source: HookSource, sessionID: String, cwd: String, received: Date) {
            self.id = id
            self.source = source
            self.sessionID = sessionID
            self.cwd = cwd
            self.received = received
        }
    }

    /// A question this young is kept whatever the sessions say: the session file may not yet
    /// say `waiting`, and the last scan may predate the question.
    public static let grace: TimeInterval = 2

    /// Whether `session` is the one that asked. Claude Code is matched by its session id,
    /// Codex by its project folder.
    public static func matches(_ session: AgentSession, source: HookSource, sessionID: String, cwd: String) -> Bool {
        switch source {
        case .claude:
            return session.tool == .claudeCode && !sessionID.isEmpty && session.toolSessionID == sessionID
        case .codex:
            guard session.tool == .codex, !cwd.isEmpty, let path = session.projectPath else { return false }
            return normalized(path) == normalized(cwd)
        }
    }

    /// The questions to let go of, oldest first. A Claude Code question goes when no listed
    /// session with its id is still waiting for the user; a Codex question goes when no Codex
    /// session in its folder is listed any more.
    public static func toRelease(_ pending: [Pending], sessions: [AgentSession], now: Date) -> [UUID] {
        pending.filter { item in
            guard now.timeIntervalSince(item.received) >= grace else { return false }
            let asking = sessions.filter {
                matches($0, source: item.source, sessionID: item.sessionID, cwd: item.cwd)
            }
            switch item.source {
            case .claude:
                return !asking.contains { if case .needsInput = $0.activity { true } else { false } }
            case .codex:
                return asking.isEmpty
            }
        }.map(\.id)
    }

    private static func normalized(_ path: String) -> String {
        (path as NSString).standardizingPath
    }
}
