import Foundation
import Testing
@testable import SymbiodockCore

struct HookQuestionTests {
    private func parse(_ name: String, source: HookSource = .claude) throws -> HookRequest {
        let data = try HookFixtures.data(name)
        return try #require(HookRequest.parse(source: source, payload: data))
    }

    @Test func parsesClaudeBashPermission() throws {
        let request = try parse("claude-permission-bash")
        #expect(request.source == .claude)
        #expect(request.sessionID == "00000000-0000-4000-8000-000000000001")
        #expect(request.cwd == "/Users/example/project")
        #expect(request.question == .permission(toolName: "Bash", summary: "touch x", canAlwaysAllow: true))
    }

    @Test func parsesCodexBashPermissionWithoutAlwaysAllow() throws {
        let request = try parse("codex-permission-bash", source: .codex)
        #expect(request.source == .codex)
        #expect(request.question == .permission(toolName: "Bash", summary: "touch x", canAlwaysAllow: false))
    }

    @Test func parsesAskUserQuestionAsChoices() throws {
        let request = try parse("claude-permission-askuserquestion")
        let expected = ChoiceQuestion(
            question: "Pick a color",
            header: "Color",
            options: [
                .init(label: "Red", description: "Choose red"),
                .init(label: "Blue", description: "Choose blue"),
            ],
            multiSelect: false
        )
        #expect(request.question == .choices([expected]))
    }

    @Test func parsesExitPlanModeAsPlanApproval() throws {
        let request = try parse("claude-permission-exitplanmode")
        guard case .planApproval(let plan) = request.question else {
            Issue.record("expected planApproval")
            return
        }
        #expect(plan.hasPrefix("Create an empty file named `z`"))
    }

    @Test func parsesFormElicitation() throws {
        let request = try parse("claude-elicitation-form")
        #expect(request.question == .elicitation(
            server: "example-server",
            message: "Sign in to continue",
            fields: [
                ElicitationField(name: "token", title: nil, isRequired: false),
                ElicitationField(name: "username", title: "Username", isRequired: true),
            ]
        ))
    }

    @Test func summaryFallsBackToFilePathThenToolName() throws {
        let file = Data(#"{"hook_event_name":"PermissionRequest","session_id":"s","cwd":"/c","tool_name":"Edit","tool_input":{"file_path":"/a/b.txt"}}"#.utf8)
        let bare = Data(#"{"hook_event_name":"PermissionRequest","session_id":"s","cwd":"/c","tool_name":"Foo"}"#.utf8)
        #expect(HookRequest.parse(source: .claude, payload: file)?.question
            == .permission(toolName: "Edit", summary: "/a/b.txt", canAlwaysAllow: false))
        #expect(HookRequest.parse(source: .claude, payload: bare)?.question
            == .permission(toolName: "Foo", summary: "Foo", canAlwaysAllow: false))
    }

    @Test func rejectsUnknownEventsPreToolUseMalformedAndUrlElicitation() {
        let unknown = Data(#"{"hook_event_name":"Stop","session_id":"s","cwd":"/c"}"#.utf8)
        let pre = Data(#"{"hook_event_name":"PreToolUse","session_id":"s","cwd":"/c","tool_name":"Bash","tool_input":{"command":"ls"}}"#.utf8)
        let url = Data(#"{"hook_event_name":"Elicitation","session_id":"s","cwd":"/c","mcp_server_name":"x","message":"m","mode":"url"}"#.utf8)
        #expect(HookRequest.parse(source: .claude, payload: unknown) == nil)
        #expect(HookRequest.parse(source: .claude, payload: pre) == nil)
        #expect(HookRequest.parse(source: .claude, payload: url) == nil)
        #expect(HookRequest.parse(source: .claude, payload: Data("not json".utf8)) == nil)
        #expect(HookRequest.parse(source: .claude, payload: Data("[1]".utf8)) == nil)
    }

    @Test func recommendedSuffixBecomesABadge() {
        let marked = ChoiceQuestion.Option(label: "Redis (Recommended)", description: nil)
        #expect(marked.isRecommended)
        #expect(marked.displayLabel == "Redis")
        #expect(marked.label == "Redis (Recommended)")
        let tight = ChoiceQuestion.Option(label: "SQLite(recommended) ", description: nil)
        #expect(tight.isRecommended)
        #expect(tight.displayLabel == "SQLite")
    }

    @Test func recommendedOnlyCountsAsASuffix() {
        let mid = ChoiceQuestion.Option(label: "Recommended setup", description: nil)
        #expect(!mid.isRecommended)
        #expect(mid.displayLabel == "Recommended setup")
        let bare = ChoiceQuestion.Option(label: "(Recommended)", description: nil)
        #expect(!bare.isRecommended)
        #expect(bare.displayLabel == "(Recommended)")
    }
}
