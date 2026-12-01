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

    var body: some View {
        if let item = questions.current {
            let session = rows.first {
                PendingRelease.matches(
                    $0.session, source: item.request.source, sessionID: item.request.sessionID,
                    cwd: item.request.cwd)
            }?.session
            QuestionCard(
                request: item.request, session: session,
                position: (questions.items.firstIndex { $0.id == item.id } ?? 0) + 1,
                count: questions.items.count,
                onAnswer: { questions.answer(item.id, with: $0) },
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
}

/// One question from an agent, with the ways to answer it. Plain on purpose: the look is
/// found with the owner on the running app.
struct QuestionCard: View {
    let request: HookRequest
    /// The listed session that asked; nil when it is not (yet) in the list.
    let session: AgentSession?
    /// Where this question stands among the pending ones, from 1.
    let position: Int
    let count: Int
    let onAnswer: (HookAnswer) -> Void
    let onTerminal: () -> Void
    let onBack: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            topBar
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(.horizontal, 18)
        .padding(.top, 4)
        .padding(.bottom, 12)
    }

    private var tool: AgentTool {
        session?.tool ?? (request.source == .codex ? .codex : .claudeCode)
    }

    private var title: String {
        if let session { return session.title }
        let folder = (request.cwd as NSString).lastPathComponent
        return folder.isEmpty || folder == "/" ? tool.displayName : folder
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            Button(action: onBack) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.6))
                    .frame(width: 18, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Back to the list")
            AgentPet(tool: tool, state: .needsInput(prompt: nil), size: 18)
                .accessibilityHidden(true)
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
            Text(tool.displayName)
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.45))
                .lineLimit(1)
            Spacer(minLength: 8)
            if count > 1 {
                Text("\(position) of \(count)")
                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.45))
                    .fixedSize()
            }
            Button(action: onTerminal) {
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

    @ViewBuilder
    private var content: some View {
        switch request.question {
        case .permission(let toolName, let summary, let canAlwaysAllow):
            PermissionBody(
                toolName: toolName, summary: summary, canAlwaysAllow: canAlwaysAllow, onAnswer: onAnswer)
        case .choices(let questions):
            ChoicesBody(questions: questions, onAnswer: onAnswer)
        case .planApproval(let plan):
            PlanBody(plan: plan, onAnswer: onAnswer)
        case .elicitation(let server, let message, let fields):
            FormBody(server: server, message: message, fields: fields, onAnswer: onAnswer)
        }
    }
}

// MARK: - Bodies

private struct PermissionBody: View {
    let toolName: String
    let summary: String
    let canAlwaysAllow: Bool
    let onAnswer: (HookAnswer) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            QuestionTitle(text: "Allow \(toolName)?")
            Text(summary)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(.white.opacity(0.85))
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, minHeight: 26, alignment: .leading)
                .background(QuestionStyle.well, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                CardButton(title: "Deny", kind: .secondary) { onAnswer(.deny(message: nil)) }
                if canAlwaysAllow {
                    CardButton(title: "Always allow", kind: .secondary) { onAnswer(.alwaysAllow) }
                }
                CardButton(title: "Allow", kind: .primary) { onAnswer(.allow) }
            }
        }
    }
}

/// `AskUserQuestion`: one question per page, its options as buttons (toggles when several
/// may be picked) and an `Other…` field; `Submit` after the last page.
private struct ChoicesBody: View {
    let questions: [ChoiceQuestion]
    let onAnswer: (HookAnswer) -> Void

    @State private var page = 0
    @State private var picks: [Set<String>]
    @State private var others: [String]

    init(questions: [ChoiceQuestion], onAnswer: @escaping (HookAnswer) -> Void) {
        self.questions = questions
        self.onAnswer = onAnswer
        _picks = State(initialValue: Array(repeating: [], count: questions.count))
        _others = State(initialValue: Array(repeating: "", count: questions.count))
    }

    private var question: ChoiceQuestion { questions[page] }
    private var isLast: Bool { page == questions.count - 1 }

    /// The page's answer: the picked labels in the options' order, then the typed text.
    private func values(_ index: Int) -> [String] {
        let picked = questions[index].options.map(\.label).filter { picks[index].contains($0) }
        let other = others[index].trimmingCharacters(in: .whitespacesAndNewlines)
        return other.isEmpty ? picked : picked + [other]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                if let header = question.header, !header.isEmpty {
                    Text(header.uppercased())
                        .font(.system(size: 9.5, weight: .semibold))
                        .tracking(0.4)
                        .foregroundStyle(AgentPalette.alert)
                        .lineLimit(1)
                        .fixedSize()
                }
                QuestionTitle(text: question.question)
                Spacer(minLength: 4)
                if questions.count > 1 { dots }
            }
            HStack(spacing: 6) {
                ForEach(question.options, id: \.label) { option in
                    OptionButton(
                        option: option, isPicked: picks[page].contains(option.label),
                        multiSelect: question.multiSelect
                    ) { toggle(option.label) }
                }
            }
            .frame(height: 36)
            HStack(spacing: 8) {
                IslandTextField(
                    text: otherBinding, placeholder: "Other…", fieldID: "choice-other",
                    onSubmit: advance)
                    .frame(height: 26)
                    .frame(maxWidth: 260)
                Spacer(minLength: 0)
                if page > 0 {
                    CardButton(title: "Back", kind: .secondary) { page -= 1 }
                }
                CardButton(title: isLast ? "Submit" : "Next", kind: .primary, action: advance)
                    .disabled(isLast ? !allAnswered : values(page).isEmpty)
            }
        }
    }

    private var dots: some View {
        HStack(spacing: 5) {
            ForEach(questions.indices, id: \.self) { index in
                Circle()
                    .fill(.white.opacity(index == page ? 0.9 : 0.25))
                    .frame(width: 5, height: 5)
                    .contentShape(Rectangle().inset(by: -3))
                    .onTapGesture { page = index }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Question \(page + 1) of \(questions.count)")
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

    private func toggle(_ label: String) {
        if question.multiSelect {
            if picks[page].contains(label) { picks[page].remove(label) } else { picks[page].insert(label) }
        } else {
            picks[page] = [label]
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

/// `ExitPlanMode`: the plan's first lines and `Approve`. Rejecting a plan is done in the
/// terminal (spec §3).
private struct PlanBody: View {
    let plan: String
    let onAnswer: (HookAnswer) -> Void

    private var firstLines: String {
        plan.split(separator: "\n", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .prefix(3)
            .joined(separator: "\n")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            QuestionTitle(text: "Approve the plan?")
            Text(firstLines.isEmpty ? "No plan text" : firstLines)
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.75))
                .lineLimit(3)
                .truncationMode(.tail)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(QuestionStyle.well, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                CardButton(title: "Approve", kind: .primary) { onAnswer(.approvePlan) }
            }
        }
    }
}

/// An MCP server's form: its message and one field per value, `Submit` or `Decline`.
private struct FormBody: View {
    let server: String
    let message: String
    let fields: [ElicitationField]
    let onAnswer: (HookAnswer) -> Void

    @State private var values: [String: String] = [:]

    /// Required fields first, otherwise in the schema's order.
    private var orderedFields: [ElicitationField] {
        fields.filter(\.isRequired) + fields.filter { !$0.isRequired }
    }

    private var canSubmit: Bool {
        fields.allSatisfy { !$0.isRequired || !(values[$0.name] ?? "").trimmingCharacters(in: .whitespaces).isEmpty }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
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

    private func binding(_ name: String) -> Binding<String> {
        Binding(get: { values[name] ?? "" }, set: { values[name] = $0 })
    }

    private func submit() {
        guard canSubmit else { return }
        onAnswer(.form(values.filter { !$0.value.isEmpty }))
    }
}

// MARK: - Parts

private enum QuestionStyle {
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

private struct OptionButton: View {
    let option: ChoiceQuestion.Option
    let isPicked: Bool
    let multiSelect: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: glyph)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(isPicked ? AgentPalette.alert : .white.opacity(0.4))
                VStack(alignment: .leading, spacing: 1) {
                    Text(option.label)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if let description = option.description, !description.isEmpty {
                        Text(description)
                            .font(.system(size: 10))
                            .foregroundStyle(.white.opacity(0.5))
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                isPicked ? AgentPalette.alert.opacity(0.16) : QuestionStyle.well,
                in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(isPicked ? AgentPalette.alert.opacity(0.8) : .white.opacity(0.1), lineWidth: 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressDimStyle())
        .accessibilityAddTraits(isPicked ? .isSelected : [])
    }

    private var glyph: String {
        switch (multiSelect, isPicked) {
        case (true, true): "checkmark.square.fill"
        case (true, false): "square"
        case (false, true): "largecircle.fill.circle"
        case (false, false): "circle"
        }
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

// MARK: - Text field

/// A single-line field on the island. The panel takes the keyboard only while it is being
/// edited (`OverlayPanel.beginTextInput`) and gives it back when editing ends or the field
/// goes away. A press on it never drags the island.
private struct IslandTextField: View {
    @Binding var text: String
    let placeholder: String
    /// Names the field's no-drag rect.
    let fieldID: String
    var onSubmit: () -> Void = {}

    @Environment(IslandGeometry.self) private var geometry: IslandGeometry?

    var body: some View {
        TextFieldRepresentable(text: $text, placeholder: placeholder, onSubmit: onSubmit)
            // One line tall, centred in whatever height the caller gives the field.
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(QuestionStyle.well, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(.white.opacity(0.1), lineWidth: 1)
            }
            .background {
                GeometryReader { proxy in
                    Color.clear
                        .onChange(of: proxy.frame(in: .global), initial: true) { _, frame in
                            geometry?.noDragRects[fieldID] = frame
                        }
                }
            }
            .onDisappear { geometry?.noDragRects[fieldID] = nil }
    }
}

private struct TextFieldRepresentable: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let onSubmit: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> IslandNSTextField {
        let field = IslandNSTextField()
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 12)
        field.textColor = .white
        field.usesSingleLineMode = true
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        field.lineBreakMode = .byTruncatingTail
        field.placeholderAttributedString = NSAttributedString(
            string: placeholder,
            attributes: [
                .foregroundColor: NSColor.white.withAlphaComponent(0.35),
                .font: NSFont.systemFont(ofSize: 12),
            ])
        field.stringValue = text
        field.delegate = context.coordinator
        return field
    }

    func updateNSView(_ field: IslandNSTextField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text { field.stringValue = text }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: TextFieldRepresentable

        init(_ parent: TextFieldRepresentable) {
            self.parent = parent
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            parent.text = field.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.insertNewline(_:)):
                parent.onSubmit()
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                (control.window as? OverlayPanel)?.endTextInput()
                return true
            default:
                return false
            }
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            guard let panel = (notification.object as? NSView)?.window as? OverlayPanel else { return }
            // Moving to another field ends this one first; give the keyboard back only if no
            // field is being edited once the click is over.
            DispatchQueue.main.async {
                if !(panel.firstResponder is NSText) { panel.endTextInput() }
            }
        }
    }
}

final class IslandNSTextField: NSTextField {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// The app has no Edit menu to turn ⌘X, ⌘C, ⌘V, ⌘A and ⌘Z into actions; do it here.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard currentEditor() != nil,
              event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting(.shift) == .command,
              let key = event.charactersIgnoringModifiers?.lowercased()
        else { return super.performKeyEquivalent(with: event) }
        let action: Selector? =
            switch key {
            case "x": #selector(NSText.cut(_:))
            case "c": #selector(NSText.copy(_:))
            case "v": #selector(NSText.paste(_:))
            case "a": #selector(NSText.selectAll(_:))
            case "z": event.modifierFlags.contains(.shift) ? Selector(("redo:")) : Selector(("undo:"))
            default: nil
            }
        guard let action else { return super.performKeyEquivalent(with: event) }
        return NSApp.sendAction(action, to: nil, from: self)
    }

    override func mouseDown(with event: NSEvent) {
        (window as? OverlayPanel)?.beginTextInput()
        super.mouseDown(with: event)
    }

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        // The field editor draws a black caret by default; the island is black.
        (currentEditor() as? NSTextView)?.insertionPointColor = .white
        return became
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        // The card went away (answered, or the island closed) while this field was edited.
        if newWindow == nil, currentEditor() != nil, let panel = window as? OverlayPanel {
            panel.endTextInput()
        }
        super.viewWillMove(toWindow: newWindow)
    }
}
