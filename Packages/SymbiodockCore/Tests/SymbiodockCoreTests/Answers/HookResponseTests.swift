import Foundation
import Testing
@testable import SymbiodockCore

struct HookResponseTests {
    private func request(_ name: String, source: HookSource = .claude) throws -> HookRequest {
        try #require(HookRequest.parse(source: source, payload: HookFixtures.data(name)))
    }

    private func object(_ data: Data?) throws -> [String: Any] {
        let data = try #require(data)
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func output(_ root: [String: Any]) throws -> [String: Any] {
        try #require(root["hookSpecificOutput"] as? [String: Any])
    }

    private func decision(_ root: [String: Any]) throws -> [String: Any] {
        let out = try output(root)
        #expect(out["hookEventName"] as? String == "PermissionRequest")
        return try #require(out["decision"] as? [String: Any])
    }

    @Test func allow() throws {
        let root = try object(HookResponse.json(for: .allow, to: request("claude-permission-bash")))
        let decision = try decision(root)
        #expect(decision["behavior"] as? String == "allow")
        #expect(decision["updatedPermissions"] == nil)
    }

    @Test func alwaysAllowEchoesSuggestions() throws {
        let root = try object(HookResponse.json(for: .alwaysAllow, to: request("claude-permission-bash")))
        let decision = try decision(root)
        #expect(decision["behavior"] as? String == "allow")
        let permissions = try #require(decision["updatedPermissions"] as? [[String: Any]])
        #expect(permissions.count == 2)
        #expect(permissions[0]["type"] as? String == "addDirectories")
        #expect(permissions[1]["mode"] as? String == "acceptEdits")
    }

    @Test func alwaysAllowWithoutSuggestionsIsNil() throws {
        #expect(try HookResponse.json(for: .alwaysAllow, to: request("codex-permission-bash", source: .codex)) == nil)
    }

    @Test func denyUsesMessageOrDefault() throws {
        let req = try request("claude-permission-bash")
        let custom = try decision(object(HookResponse.json(for: .deny(message: "No"), to: req)))
        #expect(custom["behavior"] as? String == "deny")
        #expect(custom["message"] as? String == "No")
        let fallback = try decision(object(HookResponse.json(for: .deny(message: nil), to: req)))
        #expect(fallback["message"] as? String == "Denied from Symbiodock")
    }

    @Test func choicesJoinLabelsAndEchoQuestions() throws {
        let req = try request("claude-permission-askuserquestion")
        let multi = try decision(object(HookResponse.json(for: .choices(["Pick a color": ["Red", "Blue"]]), to: req)))
        #expect(multi["behavior"] as? String == "allow")
        let input = try #require(multi["updatedInput"] as? [String: Any])
        let answers = try #require(input["answers"] as? [String: String])
        #expect(answers == ["Pick a color": "Red, Blue"])
        let questions = try #require(input["questions"] as? [[String: Any]])
        #expect(questions.count == 1)
        #expect(questions[0]["question"] as? String == "Pick a color")
        #expect(questions[0]["header"] as? String == "Color")
        let other = try decision(object(HookResponse.json(for: .choices(["Pick a color": ["Green please"]]), to: req)))
        let otherInput = try #require(other["updatedInput"] as? [String: Any])
        #expect((otherInput["answers"] as? [String: String]) == ["Pick a color": "Green please"])
    }

    @Test(arguments: [(PlanMode.auto, "auto"), (.bypassPermissions, "bypassPermissions"), (.askEachEdit, "default")])
    func approvePlanSetsTheMode(mode: PlanMode, expected: String) throws {
        let req = try request("claude-permission-exitplanmode")
        let decision = try decision(object(HookResponse.json(for: .approvePlan(mode), to: req)))
        #expect(decision["behavior"] as? String == "allow")
        let input = try #require(decision["updatedInput"] as? [String: Any])
        #expect(input["planFilePath"] as? String == "/Users/example/.claude/plans/example-plan.md")
        #expect((input["plan"] as? String)?.hasPrefix("Create an empty file") == true)
        let permissions = try #require(decision["updatedPermissions"] as? [[String: Any]])
        #expect(permissions.count == 1)
        #expect(permissions[0]["type"] as? String == "setMode")
        #expect(permissions[0]["mode"] as? String == expected)
        #expect(permissions[0]["destination"] as? String == "session")
    }

    @Test func keepPlanningDeniesWithTheNote() throws {
        let req = try request("claude-permission-exitplanmode")
        let decision = try decision(object(HookResponse.json(for: .deny(message: "Use backoff"), to: req)))
        #expect(decision["behavior"] as? String == "deny")
        #expect(decision["message"] as? String == "Use backoff")
    }

    @Test func formAcceptAndDecline() throws {
        let req = try request("claude-elicitation-form")
        let accept = try output(object(HookResponse.json(for: .form(["username": "ann"]), to: req)))
        #expect(accept["hookEventName"] as? String == "Elicitation")
        #expect(accept["action"] as? String == "accept")
        #expect((accept["content"] as? [String: String]) == ["username": "ann"])
        let decline = try output(object(HookResponse.json(for: .declineForm, to: req)))
        #expect(decline["hookEventName"] as? String == "Elicitation")
        #expect(decline["action"] as? String == "decline")
    }

    @Test func mismatchedAnswersAreNil() throws {
        let permission = try request("claude-permission-bash")
        let plan = try request("claude-permission-exitplanmode")
        let form = try request("claude-elicitation-form")
        #expect(HookResponse.json(for: .approvePlan(.auto), to: permission) == nil)
        #expect(HookResponse.json(for: .choices([:]), to: permission) == nil)
        #expect(HookResponse.json(for: .form([:]), to: permission) == nil)
        #expect(HookResponse.json(for: .allow, to: form) == nil)
        #expect(HookResponse.json(for: .declineForm, to: plan) == nil)
    }
}
