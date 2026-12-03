import AppKit
import SwiftUI
import SymbiodockCore

private struct PendingQuestionsKey: EnvironmentKey {
    static let defaultValue: PendingQuestions? = nil
}

extension EnvironmentValues {
    /// The hook questions waiting for an answer; nil where nothing can be answered (renders).
    var pendingQuestions: PendingQuestions? {
        get { self[PendingQuestionsKey.self] }
        set { self[PendingQuestionsKey.self] = newValue }
    }
}

/// The Agents tab while a hook question waits: the oldest question's card in place of the
/// list. A question the user stepped back from leaves the list in its place.
struct QuestionGate<List: View>: View {
    @ObservedObject var questions: PendingQuestions
    let rows: [AgentRow]
    let topInset: CGFloat
    let onOpen: (AgentSession) -> Void
    @ViewBuilder let list: () -> List

    /// The answer just sent, shown for a moment in place of the next card or the list.
    @State private var sent: SentAnswer?
    #if DEBUG
    @Environment(\.questionDemoState) private var demoState
    #endif

    var body: some View {
        Group {
            if let sent {
                SentConfirmation(tool: sent.tool, answer: sent.text)
                    .padding(.top, topInset)
                    .transition(.opacity)
            } else if let item = questions.current {
                let session = questions.session(for: item, in: rows.map(\.session))
                let reachable = questions.items.filter { !questions.dismissed.contains($0.id) }
                QuestionCard(
                    request: item.request, session: session,
                    position: (reachable.firstIndex { $0.id == item.id } ?? 0) + 1,
                    count: reachable.count, allowsBypass: item.allowsBypass,
                    onAnswer: { answer in
                        let confirmation = SentAnswer(
                            id: item.id, text: AnswerSummary.text(for: answer, to: item.request.question),
                            tool: QuestionCard.askingTool(request: item.request, session: session))
                        // Released meanwhile (terminal answered): nothing was delivered.
                        let delivered = questions.items.contains { $0.id == item.id }
                        questions.answer(item.id, with: answer)
                        if delivered { withAnimation(.easeOut(duration: 0.18)) { sent = confirmation } }
                    },
                    onTerminal: {
                        questions.release(item.id)
                        if let session { onOpen(session) }
                    },
                    onBack: { questions.dismissToList(item.id) })
                    // Each question starts with nothing picked and nothing typed.
                    .id(item.id)
                    .padding(.top, topInset)
                    .transition(.opacity)
            } else {
                list()
            }
        }
        .task(id: sent?.id) {
            guard sent != nil else { return }
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.18)) { sent = nil }
        }
        #if DEBUG
        .onAppear {
            if demoState == .sent {
                sent = SentAnswer(id: UUID(), text: "Approve, auto mode", tool: .claudeCode)
            }
        }
        #endif
    }
}

/// What the confirmation after an answer shows; the text is user content, never logged.
private struct SentAnswer: Equatable {
    let id: UUID
    let text: String
    let tool: AgentTool
}

/// One question from an agent, with the ways to answer it (A1 look; spec 2026-12-03).
struct QuestionCard: View {
    let request: HookRequest
    /// The listed session that asked; nil when it is not (yet) in the list.
    let session: AgentSession?
    /// Where this question stands among the pending ones, from 1.
    let position: Int
    let count: Int
    /// A plan card offers bypass permissions instead of auto mode.
    var allowsBypass = false
    let onAnswer: (HookAnswer) -> Void
    let onTerminal: () -> Void
    let onBack: () -> Void

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
    }

    private var context: CardContext {
        CardContext(
            tool: tool, title: title, queue: count > 1 ? "\(position) of \(count)" : nil,
            onTerminal: onTerminal, onBack: onBack)
    }

    private var tool: AgentTool { Self.askingTool(request: request, session: session) }

    /// The tool that asked: the listed session's, else the one the request came from.
    static func askingTool(request: HookRequest, session: AgentSession?) -> AgentTool {
        session?.tool ?? (request.source == .codex ? .codex : .claudeCode)
    }

    private var title: String {
        if let session { return session.title }
        let folder = (request.cwd as NSString).lastPathComponent
        return folder.isEmpty || folder == "/" ? tool.displayName : folder
    }

    @ViewBuilder
    private var content: some View {
        switch request.question {
        case .permission(let toolName, let summary, let canAlwaysAllow):
            PermissionBody(
                toolName: toolName, summary: summary, canAlwaysAllow: canAlwaysAllow, context: context,
                onAnswer: onAnswer)
        case .choices(let questions):
            ChoicesBody(questions: questions, context: context, onAnswer: onAnswer)
        case .planApproval(let plan):
            PlanBody(plan: plan, allowsBypass: allowsBypass, context: context, onAnswer: onAnswer)
        case .elicitation(let server, let message, let fields):
            FormBody(server: server, message: message, fields: fields, context: context, onAnswer: onAnswer)
        }
    }
}

// MARK: - Bodies

private struct PermissionBody: View {
    let toolName: String
    let summary: String
    let canAlwaysAllow: Bool
    let context: CardContext
    let onAnswer: (HookAnswer) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            QuestionLine(context: context) {
                AttentionDot()
                Text("Allow \(Text(toolName).foregroundStyle(QuestionPalette.toolName)) to run this?")
                    .foregroundStyle(.white)
                    .truncationMode(.tail)
            }
            HStack(spacing: 7) {
                Text("$").foregroundStyle(QuestionPalette.orange)
                Text(summary).foregroundStyle(Color(red: 0.96, green: 0.90, blue: 0.86))
                    .lineLimit(1).truncationMode(.middle)
            }
            .font(.system(size: 10.5, design: .monospaced))
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 20, maxHeight: 20, alignment: .leading)
            .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .padding(.leading, 16)
            .padding(.top, 1)
            .padding(.bottom, 3)
            QuestionList(overflows: false) {
                QuestionRow(number: 1, label: "Allow", description: "Run it once", tone: .green, height: 20) {
                    onAnswer(.allow)
                }
                if canAlwaysAllow {
                    QuestionRow(
                        number: 2, label: "Always allow", description: "Don’t ask again for this", tone: .blue,
                        height: 20
                    ) { onAnswer(.alwaysAllow) }
                }
                QuestionRow(
                    number: canAlwaysAllow ? 3 : 2, label: "Deny", description: "Tell \(context.tool.displayName) no",
                    tone: .red, height: 20, labelColor: QuestionPalette.denyLabel
                ) { onAnswer(.deny(message: nil)) }
            }
            Spacer(minLength: 0)
            QuestionFooter(context: context) { EmptyView() }
        }
    }
}

/// `AskUserQuestion`: one question per page, its options as stacked rows (toggles when several
/// may be picked), a "Something else…" field row, and `Next` / `Submit` at the bottom.
private struct ChoicesBody: View {
    let questions: [ChoiceQuestion]
    let context: CardContext
    let onAnswer: (HookAnswer) -> Void

    @State private var page = 0
    /// Picked option indices per page.
    @State private var picks: [Set<Int>]
    @State private var others: [String]

    init(questions: [ChoiceQuestion], context: CardContext, onAnswer: @escaping (HookAnswer) -> Void) {
        self.questions = questions
        self.context = context
        self.onAnswer = onAnswer
        _picks = State(initialValue: Array(repeating: [], count: questions.count))
        _others = State(initialValue: Array(repeating: "", count: questions.count))
    }

    private var question: ChoiceQuestion { questions[page] }
    private var isLast: Bool { page == questions.count - 1 }

    /// The page's answer: the picked labels in the options' order, then the typed text.
    private func values(_ index: Int) -> [String] {
        let options = questions[index].options
        let picked = options.indices.filter { picks[index].contains($0) }.map { options[$0].label }
        let other = others[index].trimmingCharacters(in: .whitespacesAndNewlines)
        return other.isEmpty ? picked : picked + [other]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            QuestionLine(context: context) {
                if let header = question.header, !header.isEmpty {
                    Text(header.uppercased())
                        .font(.system(size: 8.5, weight: .bold)).tracking(0.7)
                        .foregroundStyle(QuestionPalette.orange).fixedSize()
                }
                Text(question.question).foregroundStyle(.white).truncationMode(.tail)
            }
            QuestionList(overflows: question.options.count + 1 > 4) {
                ForEach(Array(question.options.enumerated()), id: \.offset) { index, option in
                    let picked = picks[page].contains(index)
                    QuestionRow(
                        number: index + 1, label: option.displayLabel, description: option.description, tone: .blue,
                        height: 21, isTinted: false, isSelected: picked, isRecommended: option.isRecommended,
                        showsCheck: question.multiSelect && picked
                    ) { toggle(index) }
                }
                QuestionFieldRow(
                    number: question.options.count + 1, tone: .blue, height: 21, placeholder: "Something else…",
                    fieldID: "choice-other", text: otherBinding,
                    isSelected: !others[page].trimmingCharacters(in: .whitespaces).isEmpty, onSubmit: advance
                ) { EmptyView() }
            }
            QuestionFooter(
                context: context, pages: (page, questions.count), onPage: { page = $0 }
            ) {
                SubmitButton(
                    title: isLast ? "Submit ↵" : "Next ↵",
                    isEnabled: isLast ? allAnswered : !values(page).isEmpty, action: advance)
            }
        }
    }

    /// Typing in a single-choice question replaces the picked option.
    private var otherBinding: Binding<String> {
        Binding(
            get: { others[page] },
            set: { text in
                others[page] = text
                if !question.multiSelect, !text.trimmingCharacters(in: .whitespaces).isEmpty {
                    picks[page] = []
                }
            })
    }

    private func toggle(_ index: Int) {
        if question.multiSelect {
            if picks[page].contains(index) { picks[page].remove(index) } else { picks[page].insert(index) }
        } else {
            picks[page] = [index]
            others[page] = ""
        }
    }

    /// Every page has an answer: `Submit` sends them all at once.
    private var allAnswered: Bool {
        questions.indices.allSatisfy { !values($0).isEmpty }
    }

    private func advance() {
        guard !values(page).isEmpty else { return }
        guard isLast else {
            page += 1
            return
        }
        // A page skipped through the dots still needs its answer.
        if let open = questions.indices.first(where: { values($0).isEmpty }) {
            page = open
            return
        }
        var answers: [String: [String]] = [:]
        for index in questions.indices where answers[questions[index].question] == nil {
            answers[questions[index].question] = values(index)
        }
        onAnswer(.choices(answers))
    }
}

/// `ExitPlanMode`: the plan's first lines and the terminal's three choices; the third turns
/// into a note field (spec §2, §4).
private struct PlanBody: View {
    let plan: String
    let allowsBypass: Bool
    let context: CardContext
    let onAnswer: (HookAnswer) -> Void

    /// Built once per card, not on every redraw.
    let preview: PlanPreview

    @State private var isWritingNote = false
    @State private var note = ""
    #if DEBUG
    @Environment(\.questionDemoState) private var demoState
    #endif

    init(plan: String, allowsBypass: Bool, context: CardContext, onAnswer: @escaping (HookAnswer) -> Void) {
        self.plan = plan
        self.allowsBypass = allowsBypass
        self.context = context
        self.onAnswer = onAnswer
        self.preview = PlanPreview(plan: plan)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            QuestionLine(context: context) {
                AttentionDot()
                Text("Approve the plan?").foregroundStyle(.white).fixedSize()
                if let title = preview.title {
                    Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.5))
                        .truncationMode(.tail)
                }
            }
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(preview.lines.enumerated()), id: \.offset) { _, line in planLine(line) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 28)
            .padding(.leading, 16)
            .padding(.bottom, 2)
            QuestionList(overflows: false) {
                QuestionRow(
                    number: 1, label: allowsBypass ? "Yes, bypass permissions" : "Yes, and use auto mode",
                    description: allowsBypass ? "No further prompts this session" : "Auto mode for this session",
                    tone: .green, height: 18
                ) { onAnswer(.approvePlan(allowsBypass ? .bypassPermissions : .auto)) }
                QuestionRow(
                    number: 2, label: "Yes, manually approve edits", description: "You approve every edit",
                    tone: .blue, height: 18
                ) { onAnswer(.approvePlan(.askEachEdit)) }
                if isWritingNote {
                    QuestionFieldRow(
                        number: 3, tone: .orange, height: 18, placeholder: "Tell Claude what to change…",
                        fieldID: "plan-note", text: $note, isSelected: true, focusOnAppear: true,
                        onCancel: { isWritingNote = false; note = "" },
                        onSubmit: keepPlanning
                    ) {
                        SubmitButton(title: "Send ↵", color: QuestionPalette.orange, isEnabled: true, action: keepPlanning)
                    }
                } else {
                    QuestionRow(
                        number: 3, label: "Tell Claude what to change", description: "Keep planning with a note",
                        tone: .orange, height: 18
                    ) { isWritingNote = true }
                }
            }
            Spacer(minLength: 0)
            QuestionFooter(context: context) { EmptyView() }
        }
        #if DEBUG
        .onAppear { if demoState == .planNote { isWritingNote = true } }
        #endif
    }

    /// A numbered step's number is orange.
    private func planLine(_ line: String) -> some View {
        let number = line.prefix { $0.isNumber || $0 == "." }
        let hasNumber = number.count > 1 && number.last == "."
        let numberText = Text(hasNumber ? String(number) : "").foregroundColor(QuestionPalette.orange)
        let rest = hasNumber ? line.dropFirst(number.count).trimmingCharacters(in: .whitespaces) : line
        return Text("\(numberText)\(hasNumber ? " " : "")\(rest)")
            .font(.system(size: 10))
            .foregroundStyle(.white.opacity(0.72))
            .lineLimit(1)
            .frame(height: 14, alignment: .leading)
    }

    private func keepPlanning() {
        let text = note.trimmingCharacters(in: .whitespacesAndNewlines)
        onAnswer(.deny(message: text.isEmpty ? "Keep planning." : text))
    }
}

/// An MCP server's form: its message and one field per value, `Submit` or `Decline`.
private struct FormBody: View {
    let server: String
    let message: String
    let fields: [ElicitationField]
    let context: CardContext
    let onAnswer: (HookAnswer) -> Void

    @State private var values: [String: String] = [:]

    /// Required fields first, otherwise in the schema's order.
    private var orderedFields: [ElicitationField] {
        fields.filter(\.isRequired) + fields.filter { !$0.isRequired }
    }

    private var canSubmit: Bool {
        fields.allSatisfy { !$0.isRequired || !trimmed(values[$0.name]).isEmpty }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            LegacyTopBar(context: context)
            HStack(spacing: 6) {
                QuestionTitle(text: message.isEmpty ? "A form needs filling in" : message)
                Spacer(minLength: 4)
                if !server.isEmpty {
                    Text(server)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.white.opacity(0.45))
                        .lineLimit(1)
                }
            }
            GeometryReader { proxy in
                let spacing: CGFloat = 8
                let count = CGFloat(max(fields.count, 1))
                let width = max(150, (proxy.size.width - spacing * (count - 1)) / count)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: spacing) {
                        ForEach(orderedFields, id: \.name) { field in
                            IslandTextField(
                                text: binding(field.name),
                                placeholder: (field.title ?? field.name) + (field.isRequired ? " *" : ""),
                                fieldID: "form-\(field.name)", onSubmit: submit)
                                .frame(width: width, height: 26)
                        }
                    }
                }
            }
            .frame(height: 26)
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                CardButton(title: "Decline", kind: .secondary) { onAnswer(.declineForm) }
                CardButton(title: "Submit", kind: .primary, action: submit)
                    .disabled(!canSubmit)
            }
        }
    }

    private func trimmed(_ value: String?) -> String {
        (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func binding(_ name: String) -> Binding<String> {
        Binding(get: { values[name] ?? "" }, set: { values[name] = $0 })
    }

    private func submit() {
        guard canSubmit else { return }
        let sent = values.mapValues { trimmed($0) }.filter { !$0.value.isEmpty }
        onAnswer(.form(sent))
    }
}

// MARK: - Parts

enum QuestionStyle {
    static let well = Color.white.opacity(0.08)
}

private struct QuestionTitle: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white)
            .lineLimit(1)
            .truncationMode(.tail)
            .minimumScaleFactor(0.85)
    }
}

/// The first card's top bar. Used only by the form body (`FormBody`).
private struct LegacyTopBar: View {
    let context: CardContext

    var body: some View {
        HStack(spacing: 8) {
            Button(action: context.onBack) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.6))
                    .frame(width: 18, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Back to the list")
            AgentPet(tool: context.tool, state: .needsInput(prompt: nil), size: 18)
                .accessibilityHidden(true)
            Text(context.title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
            Text(context.tool.displayName)
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.45))
                .lineLimit(1)
            Spacer(minLength: 8)
            if let queue = context.queue {
                Text(queue)
                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.45))
                    .fixedSize()
            }
            Button(action: context.onTerminal) {
                HStack(spacing: 3) {
                    Text("Answer in terminal")
                    Image(systemName: "arrow.up.forward").font(.system(size: 8, weight: .bold))
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.6))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .fixedSize()
        }
        .frame(height: 20)
    }
}

private struct CardButton: View {
    enum Kind { case primary, secondary }

    let title: String
    let kind: Kind
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(kind == .primary ? .black : .white.opacity(0.85))
                .padding(.horizontal, 12)
                .frame(height: 26)
                .background(
                    kind == .primary ? Color.white : Color.white.opacity(0.12),
                    in: Capsule())
                .opacity(isEnabled ? 1 : 0.35)
                .contentShape(Capsule())
        }
        .buttonStyle(PressDimStyle())
        .fixedSize()
    }
}

private struct PressDimStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.6 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
