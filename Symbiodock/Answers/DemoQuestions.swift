#if DEBUG
import Foundation
import SymbiodockCore

/// Hook questions for looking at the question card without an agent or a socket:
/// `open --env SYMBIODOCK_DEMO_QUESTION=permission build/Build/Products/Debug/Symbiodock.app`.
/// The value picks the question: `permission`, `choices`, `plan`, `plan-bypass`, `form`, `recommended`, or `pages` (two
/// multi-select questions). The payloads are the captured fixtures in
/// `Packages/SymbiodockCore/Tests/SymbiodockCoreTests/Fixtures/Hooks/`. Answering one only
/// removes it.
@MainActor
enum DemoQuestions {
    static var requested: String? {
        ProcessInfo.processInfo.environment["SYMBIODOCK_DEMO_QUESTION"]
    }

    static func apply(_ name: String, to questions: PendingQuestions) {
        guard let request = request(name) else { return }
        questions.addDemo(request, allowsBypass: name == "plan-bypass")
    }

    static func request(_ name: String) -> HookRequest? {
        let payload: String
        switch name {
        case "permission": payload = permission
        case "choices": payload = choices
        case "pages": payload = pages
        case "recommended": payload = recommended
        case "plan", "plan-bypass": payload = plan
        case "form": payload = form
        default: return nil
        }
        return HookRequest.parse(source: .claude, payload: Data(payload.utf8))
    }

    /// `claude-permission-bash.json`
    private static let permission = #"""
        {"cwd":"/Users/example/project","hook_event_name":"PermissionRequest","permission_mode":"default",
         "permission_suggestions":[{"destination":"session","directories":["/Users/example/project"],"type":"addDirectories"},
                                   {"destination":"session","mode":"acceptEdits","type":"setMode"}],
         "session_id":"00000000-0000-4000-8000-000000000001",
         "tool_input":{"command":"touch x","description":"Create empty file named x"},"tool_name":"Bash"}
        """#

    /// `claude-permission-askuserquestion.json`
    private static let choices = #"""
        {"cwd":"/Users/example/project","hook_event_name":"PermissionRequest","permission_mode":"bypassPermissions",
         "session_id":"00000000-0000-4000-8000-000000000001",
         "tool_input":{"questions":[{"header":"Color","multiSelect":false,
            "options":[{"description":"Choose red","label":"Red"},{"description":"Choose blue","label":"Blue"}],
            "question":"Pick a color"}]},
         "tool_name":"AskUserQuestion"}
        """#

    /// One question whose first option is marked "(Recommended)": the badge.
    private static let recommended = #"""
        {"cwd":"/Users/example/project","hook_event_name":"PermissionRequest","permission_mode":"bypassPermissions",
         "session_id":"00000000-0000-4000-8000-000000000001",
         "tool_input":{"questions":[{"header":"Database","multiSelect":false,"question":"Which store should hold the sessions?",
            "options":[{"description":"Fast, in memory, shared","label":"Redis (Recommended)"},
                       {"description":"One file, no server","label":"SQLite"},
                       {"description":"Full database, more setup","label":"Postgres"}]}]},
         "tool_name":"AskUserQuestion"}
        """#

    /// Two questions, the first multi-select with four options: the page dots and toggles.
    private static let pages = #"""
        {"cwd":"/Users/example/project","hook_event_name":"PermissionRequest","permission_mode":"bypassPermissions",
         "session_id":"00000000-0000-4000-8000-000000000001",
         "tool_input":{"questions":[
            {"header":"Checks","multiSelect":true,"question":"Which checks should run before the release?",
             "options":[{"label":"Unit tests","description":"swift test in the core package"},
                        {"label":"Release build","description":"xcodebuild -configuration Release"},
                        {"label":"Intel build","description":"x86_64 slice under Rosetta"},
                        {"label":"Notarize","description":"Submit to the notary service"}]},
            {"header":"Channel","multiSelect":false,"question":"Where should the build go?",
             "options":[{"label":"GitHub","description":"Draft release"},{"label":"Website","description":"Download page"}]}]},
         "tool_name":"AskUserQuestion"}
        """#

    /// Shaped like `claude-permission-exitplanmode.json`, with a title and numbered steps so the
    /// card's preview has lines to show.
    private static let plan = #"""
        {"cwd":"/Users/example/project","hook_event_name":"PermissionRequest","permission_mode":"plan",
         "session_id":"00000000-0000-4000-8000-000000000001",
         "tool_input":{"plan":"# Fix the login redirect\n\n1. Read the session middleware and find where the redirect target is dropped.\n2. Keep the `next` parameter through the OAuth round trip.\n3. Add a regression test for the signed-out deep link.\n",
                       "planFilePath":"/Users/example/.claude/plans/example-plan.md"},
         "tool_name":"ExitPlanMode"}
        """#

    /// `claude-elicitation-form.json`
    private static let form = #"""
        {"session_id":"00000000-0000-4000-8000-000000000001","cwd":"/Users/example/project",
         "hook_event_name":"Elicitation","mcp_server_name":"example-server","message":"Sign in to continue","mode":"form",
         "requested_schema":{"type":"object","properties":{"username":{"type":"string","title":"Username"},"token":{"type":"string"}},
                             "required":["username"]}}
        """#
}
#endif
