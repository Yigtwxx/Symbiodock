#if DEBUG
import Foundation
import SymbiodockCore

/// A fixed set of sessions for looking at the Agents tab without running an agent:
/// `open --env SYMBIODOCK_DEMO_AGENTS=1 build/Build/Products/Debug/Symbiodock.app`.
/// The value picks the set: `1` all states, `working`, `finished`, `quiet`, `branches`, `compacting`,
/// `step` (one Claude Code session with its step, model and context; `step-idle`, `step-full`).
@MainActor
enum DemoAgents {
    static var requested: String? {
        ProcessInfo.processInfo.environment["SYMBIODOCK_DEMO_AGENTS"]
    }

    static func apply(_ set: String, to state: IslandState, now: Date = Date()) {
        func session(
            _ id: String, _ tool: AgentTool, _ title: String, _ project: String,
            _ activity: AgentActivity, minutes: Double
        ) -> AgentSession {
            AgentSession(
                id: id, tool: tool, title: title, projectPath: "/Users/demo/\(project)",
                activity: activity, since: now.addingTimeInterval(-minutes * 60), pid: nil,
                hostAppPID: ProcessInfo.processInfo.processIdentifier)
        }
        func sub(_ id: String, _ title: String, finished: Bool = false, minutes: Double) -> AgentSubagent {
            AgentSubagent(
                id: id, title: title, isFinished: finished, since: now.addingTimeInterval(-minutes * 60))
        }
        var ask = session(
            "a", .claudeCode, "fix-login-flow", "storefront",
            .needsInput(prompt: "Which of the two migrations should run first?"), minutes: 1)
        ask.subagents = [
            sub("a1", "Explore the auth module", minutes: 3),
            sub("a2", "Review the migration order", minutes: 0.4),
            sub("a3", "Find the flaky login test", finished: true, minutes: 0.5),
        ]
        var work = session("b", .codex, "Tune the monitor", "dotfiles", .working, minutes: 2)
        work.subagents = [
            sub("b1", "notch market research", minutes: 2),
            sub("b2", "macos feasibility research", minutes: 1),
            sub("b3", "inspect product spec", finished: true, minutes: 1.5),
            sub("b4", "fresh builder ideas", finished: true, minutes: 0.5),
        ]
        let opus = AgentModel(id: "claude-opus-5-5")
        func insight(_ step: AgentStep?, tokens: Int, turn: AgentTurnSummary? = nil) -> AgentInsight {
            AgentInsight(
                step: step, lastTurn: turn, model: opus, effort: .high,
                context: AgentContextUse(tokens: tokens, window: AgentContextUse.standardWindow))
        }
        let editing = AgentStep(kind: .edit, name: "Edit", detail: "AgentsContent.swift")
        let testing = AgentStep(kind: .command, name: "Bash", detail: "swift test --package-path Packages/SymbiodockCore")
        let lastTurn = AgentTurnSummary(editedFiles: 3, commands: 4, endedAt: now.addingTimeInterval(-70))
        ask.insight = insight(nil, tokens: 41_000)
        var done = session("c", .claudeCode, "api-refactor", "backend", .idle, minutes: 0.5)
        done.insight = insight(nil, tokens: 96_000, turn: lastTurn)
        var doneWorking = session("c", .claudeCode, "api-refactor", "backend", .working, minutes: 3)
        doneWorking.insight = insight(testing, tokens: 92_000)
        let open = session("d", .geminiCLI, "notes", "notes", .running, minutes: 40)
        let idle = session("e", .aider, "parser", "parser", .idle, minutes: 12)

        var solo = session("s", .claudeCode, "symbiodock-d1", "Symbiodock", .working, minutes: 14)
        solo.insight = insight(editing, tokens: 128_000)

        switch set {
        case "step":
            state.setAgentSessions([solo])
        case "step-idle":
            var idleSolo = session("s", .claudeCode, "symbiodock-d1", "Symbiodock", .idle, minutes: 0.5)
            idleSolo.insight = insight(nil, tokens: 128_000, turn: lastTurn)
            state.setAgentSessions([idleSolo])
        case "step-full":
            solo.insight = insight(testing, tokens: 176_000)
            state.setAgentSessions([solo])
        case "working":
            state.setAgentSessions([work, idle])
        case "finished":
            state.setAgentSessions([session("c", .claudeCode, "api-refactor", "backend", .working, minutes: 3)])
            state.setAgentSessions([done])
        case "branches":
            state.setAgentSessions([work])
        case "quiet":
            state.setAgentSessions([open, idle])
        case "compacting":
            state.setAgentSessions([
                session("c", .claudeCode, "api-refactor", "backend", .compacting, minutes: 0.5), idle,
            ])
        default:
            // `c` is seen working first, so that it shows as finished.
            state.setAgentSessions([ask, work, doneWorking, open, idle])
            state.setAgentSessions([ask, work, done, open, idle])
        }
    }
}
#endif
