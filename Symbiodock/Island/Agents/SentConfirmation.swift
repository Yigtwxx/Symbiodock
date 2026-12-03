import SwiftUI
import SymbiodockCore

/// Shown for a moment after an answer (spec §5); display only, the answer is already sent.
struct SentConfirmation: View {
    let tool: AgentTool
    let answer: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    var body: some View {
        HStack(spacing: 11) {
            Text("✓").font(.system(size: 14, weight: .heavy)).foregroundStyle(Color(red: 0.02, green: 0.13, blue: 0.08))
                .frame(width: 28, height: 28)
                .background(QuestionPalette.mint, in: Circle())
                .shadow(color: QuestionPalette.mint.opacity(0.55), radius: 10)
            VStack(alignment: .leading, spacing: 1) {
                Text("Sent to \(tool.displayName)").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                Text(answer).font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .opacity(shown ? 1 : 0)
        .scaleEffect(shown || reduceMotion ? 1 : 0.96)
        .onAppear { withAnimation(.easeOut(duration: 0.18)) { shown = true } }
        .accessibilityElement(children: .combine)
    }
}

/// The short text under "Sent to …". It is user content: never log it.
enum AnswerSummary {
    static func text(for answer: HookAnswer, to question: HookQuestion) -> String {
        switch answer {
        case .allow: return "Allow"
        case .alwaysAllow: return "Always allow"
        case .deny(let message):
            if case .planApproval = question { return "Keep planning" }
            return message == nil ? "Deny" : "Deny with a note"
        case .choices(let answers):
            if case .choices(let questions) = question {
                let ordered = questions.compactMap { answers[$0.question] }.flatMap { $0 }
                if !ordered.isEmpty {
                    return ordered.map { displayValue($0, in: questions) }.joined(separator: ", ")
                }
            }
            return answers.values.flatMap { $0 }.joined(separator: ", ")
        case .approvePlan(let mode):
            switch mode {
            case .auto: return "Approve, auto mode"
            case .bypassPermissions: return "Approve, bypass permissions"
            case .askEachEdit: return "Approve, manually approve edits"
            }
        case .form: return "Form"
        case .declineForm: return "Declined"
        }
    }

    /// A picked option's label, shown without its "(Recommended)" suffix. Typed text matches no
    /// label and stays as it is. Only the summary changes: the answer sent to Claude keeps `label`.
    private static func displayValue(_ value: String, in questions: [ChoiceQuestion]) -> String {
        for question in questions {
            if let option = question.options.first(where: { $0.label == value }) {
                return option.displayLabel
            }
        }
        return value
    }
}

#if DEBUG
/// Render-only starting states for the question card (never set in a real run).
enum QuestionDemoState {
    case none, planNote, sent
}

private struct QuestionDemoStateKey: EnvironmentKey {
    static let defaultValue = QuestionDemoState.none
}

extension EnvironmentValues {
    var questionDemoState: QuestionDemoState {
        get { self[QuestionDemoStateKey.self] }
        set { self[QuestionDemoStateKey.self] = newValue }
    }
}
#endif
