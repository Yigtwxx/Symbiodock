import Foundation

public enum HookSource: String, Sendable, Codable {
    case claude, codex
}

public struct ChoiceQuestion: Sendable, Equatable {
    public struct Option: Sendable, Equatable {
        public let label: String
        public let description: String?

        public init(label: String, description: String?) {
            self.label = label
            self.description = description
        }
    }

    public let question: String
    public let header: String?
    public let options: [Option]
    public let multiSelect: Bool

    public init(question: String, header: String?, options: [Option], multiSelect: Bool) {
        self.question = question
        self.header = header
        self.options = options
        self.multiSelect = multiSelect
    }
}

extension ChoiceQuestion.Option {
    /// Claude marks the option it suggests by ending the label with "(Recommended)".
    public var isRecommended: Bool { strippedRecommendation != nil }

    /// The label to show: without the "(Recommended)" suffix. Answers keep using `label`,
    /// because the agent matches answers by label.
    public var displayLabel: String { strippedRecommendation ?? label }

    private var strippedRecommendation: String? {
        guard let range = label.range(
            of: #"\s*\(recommended\)\s*$"#, options: [.regularExpression, .caseInsensitive])
        else { return nil }
        let rest = label[..<range.lowerBound].trimmingCharacters(in: .whitespaces)
        return rest.isEmpty ? nil : rest
    }
}

public struct ElicitationField: Sendable, Equatable {
    public let name: String
    public let title: String?
    public let isRequired: Bool

    public init(name: String, title: String?, isRequired: Bool) {
        self.name = name
        self.title = title
        self.isRequired = isRequired
    }
}

public enum HookQuestion: Sendable, Equatable {
    case permission(toolName: String, summary: String, canAlwaysAllow: Bool)
    case choices([ChoiceQuestion])
    case planApproval(plan: String)
    case elicitation(server: String, message: String, fields: [ElicitationField])
}

/// A question an agent's hook asked, parsed from the hook's stdin JSON.
public struct HookRequest: Sendable {
    public let source: HookSource
    public let sessionID: String
    public let cwd: String
    public let question: HookQuestion
    /// The original bytes; the reply echoes parts of it back unchanged.
    public let payload: Data

    /// Returns nil for events Symbiodock does not answer (the terminal asks instead).
    public static func parse(source: HookSource, payload: Data) -> HookRequest? {
        guard let object = try? JSONSerialization.jsonObject(with: payload) as? [String: Any],
              let event = object["hook_event_name"] as? String,
              let question = question(event: event, object: object)
        else { return nil }
        return HookRequest(
            source: source,
            sessionID: object["session_id"] as? String ?? "",
            cwd: object["cwd"] as? String ?? "",
            question: question,
            payload: payload
        )
    }

    private static func question(event: String, object: [String: Any]) -> HookQuestion? {
        switch event {
        case "PermissionRequest": return permissionQuestion(object)
        case "Elicitation": return elicitationQuestion(object)
        default: return nil
        }
    }

    private static func permissionQuestion(_ object: [String: Any]) -> HookQuestion? {
        guard let tool = object["tool_name"] as? String else { return nil }
        let input = object["tool_input"] as? [String: Any] ?? [:]
        switch tool {
        case "AskUserQuestion":
            let raw = input["questions"] as? [[String: Any]] ?? []
            let questions = raw.compactMap(choiceQuestion)
            return questions.isEmpty ? nil : .choices(questions)
        case "ExitPlanMode":
            return .planApproval(plan: input["plan"] as? String ?? "")
        default:
            let summary = input["command"] as? String ?? input["file_path"] as? String ?? tool
            let suggestions = object["permission_suggestions"] as? [Any] ?? []
            return .permission(toolName: tool, summary: summary, canAlwaysAllow: !suggestions.isEmpty)
        }
    }

    private static func choiceQuestion(_ raw: [String: Any]) -> ChoiceQuestion? {
        guard let text = raw["question"] as? String else { return nil }
        let options = (raw["options"] as? [[String: Any]] ?? []).compactMap { option -> ChoiceQuestion.Option? in
            guard let label = option["label"] as? String else { return nil }
            return .init(label: label, description: option["description"] as? String)
        }
        return ChoiceQuestion(
            question: text,
            header: raw["header"] as? String,
            options: options,
            multiSelect: raw["multiSelect"] as? Bool ?? false
        )
    }

    private static func elicitationQuestion(_ object: [String: Any]) -> HookQuestion? {
        guard object["mode"] as? String == "form" else { return nil }
        let schema = object["requested_schema"] as? [String: Any] ?? [:]
        let properties = schema["properties"] as? [String: Any] ?? [:]
        let required = Set(schema["required"] as? [String] ?? [])
        let fields = properties.keys.sorted().map { name in
            let property = properties[name] as? [String: Any]
            return ElicitationField(name: name, title: property?["title"] as? String, isRequired: required.contains(name))
        }
        return .elicitation(
            server: object["mcp_server_name"] as? String ?? "",
            message: object["message"] as? String ?? "",
            fields: fields
        )
    }
}
