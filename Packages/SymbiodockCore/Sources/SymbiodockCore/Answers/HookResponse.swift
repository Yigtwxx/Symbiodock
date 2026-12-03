import Foundation

/// How the session continues after an approved plan; mirrors the terminal's plan choices (spec §4).
public enum PlanMode: Sendable, Equatable {
    case auto, bypassPermissions, askEachEdit

    var permissionMode: String {
        switch self {
        case .auto: "auto"
        case .bypassPermissions: "bypassPermissions"
        case .askEachEdit: "default"
        }
    }
}

public enum HookAnswer: Sendable, Equatable {
    case allow, alwaysAllow, deny(message: String?)
    /// Question text to the selected labels, or typed "Other" text.
    case choices([String: [String]])
    case approvePlan(PlanMode)
    case form([String: String])
    case declineForm
}

public enum HookResponse {
    /// nil means "no decision": the bridge prints nothing and the tool asks in the terminal.
    public static func json(for answer: HookAnswer, to request: HookRequest) -> Data? {
        guard let root = try? JSONSerialization.jsonObject(with: request.payload) as? [String: Any],
              let output = output(for: answer, question: request.question, root: root)
        else { return nil }
        return try? JSONSerialization.data(withJSONObject: ["hookSpecificOutput": output], options: [.sortedKeys])
    }

    private static func output(for answer: HookAnswer, question: HookQuestion, root: [String: Any]) -> [String: Any]? {
        let input = root["tool_input"] as? [String: Any] ?? [:]
        switch (question, answer) {
        case (.permission, .allow):
            return permission(["behavior": "allow"])
        case (.permission, .alwaysAllow):
            guard let suggestions = root["permission_suggestions"] as? [Any], !suggestions.isEmpty else { return nil }
            return permission(["behavior": "allow", "updatedPermissions": suggestions])
        case (.permission, .deny(let message)), (.planApproval, .deny(let message)):
            return permission(["behavior": "deny", "message": message ?? "Denied from Symbiodock"])
        case (.choices(let questions), .choices(let picked)):
            let answers = picked.mapValues { $0.joined(separator: ", ") }
            let echoed = input["questions"] ?? questions.map { ["question": $0.question] }
            return permission(["behavior": "allow", "updatedInput": ["questions": echoed, "answers": answers]])
        case (.planApproval, .approvePlan(let mode)):
            return permission([
                "behavior": "allow",
                "updatedInput": input,
                "updatedPermissions": [["type": "setMode", "mode": mode.permissionMode, "destination": "session"]],
            ])
        case (.elicitation, .form(let content)):
            return ["hookEventName": "Elicitation", "action": "accept", "content": content]
        case (.elicitation, .declineForm):
            return ["hookEventName": "Elicitation", "action": "decline"]
        default:
            return nil
        }
    }

    private static func permission(_ decision: [String: Any]) -> [String: Any] {
        ["hookEventName": "PermissionRequest", "decision": decision]
    }
}
