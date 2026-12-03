import SwiftUI
import SymbiodockCore

/// The question card's colours (spec §3). Amber stays the attention colour only.
enum QuestionPalette {
    static let green = Color(red: 0x30 / 255, green: 0xD1 / 255, blue: 0x58 / 255)
    static let blue = Color(red: 0x0A / 255, green: 0x84 / 255, blue: 0xFF / 255)
    static let orange = Color(red: 1, green: 0x9F / 255, blue: 0x0A / 255)
    static let red = Color(red: 1, green: 0x5F / 255, blue: 0x57 / 255)
    static let denyLabel = Color(red: 1, green: 0x7B / 255, blue: 0x74 / 255)
    static let toolName = Color(red: 1, green: 0xB5 / 255, blue: 0x61 / 255)
    static let link = Color(red: 122 / 255, green: 182 / 255, blue: 1).opacity(0.85)
    static let pageDot = Color(red: 0x5E / 255, green: 0xA8 / 255, blue: 1)
    static let mint = Color(red: 0x63 / 255, green: 0xE6 / 255, blue: 0xA9 / 255)
    static let badgeOnSelected = Color(red: 0x7C / 255, green: 0xE8 / 255, blue: 0x9A / 255)
    static let amber = Color(red: 1, green: 0xD6 / 255, blue: 0x0A / 255)
}

enum RowTone {
    case green, blue, orange, red

    var color: Color {
        switch self {
        case .green: QuestionPalette.green
        case .blue: QuestionPalette.blue
        case .orange: QuestionPalette.orange
        case .red: QuestionPalette.red
        }
    }
}

/// Who asked, passed from the card shell to every body.
struct CardContext {
    let tool: AgentTool
    let title: String
    /// "2 of 3" when several questions wait; nil for one.
    let queue: String?
    let onTerminal: () -> Void
    let onBack: () -> Void
}

/// The 20 pt line on top: back chevron, then the type's own content.
struct QuestionLine<Content: View>: View {
    let context: CardContext
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(spacing: 6) {
            Button(action: context.onBack) {
                Text("‹").font(.system(size: 16)).foregroundStyle(.white.opacity(0.45))
                    .frame(width: 10, height: 20).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Back to the list")
            content()
        }
        .font(.system(size: 12.5, weight: .semibold))
        .lineLimit(1)
        .frame(height: 20)
    }
}

/// The amber "needs you" dot.
struct AttentionDot: View {
    var body: some View {
        Circle().fill(QuestionPalette.amber).frame(width: 6, height: 6)
            .shadow(color: QuestionPalette.amber.opacity(0.8), radius: 3)
    }
}

/// The numbered key at the start of a row.
struct NumberKey: View {
    let number: Int
    let tone: RowTone
    /// Permission and plan keys carry their tone; choice keys only once picked.
    let isTinted: Bool
    let isSelected: Bool

    var body: some View {
        Text("\(number)")
            .font(.system(size: 9, weight: .semibold, design: .monospaced))
            .foregroundStyle(isSelected ? Color(red: 0.02, green: 0.07, blue: 0.12) : isTinted ? tone.color : .white.opacity(0.6))
            .frame(width: 14, height: 14)
            .background(isSelected ? tone.color : .clear, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            .overlay {
                if !isSelected {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(isTinted ? tone.color.opacity(0.6) : .white.opacity(0.22), lineWidth: 1)
                }
            }
    }
}

struct RecommendedBadge: View {
    let onSelectedRow: Bool

    var body: some View {
        Text("Recommended")
            .font(.system(size: 8.5, weight: .bold))
            .tracking(0.2)
            .foregroundStyle(onSelectedRow ? QuestionPalette.badgeOnSelected : QuestionPalette.green)
            .padding(.horizontal, 5)
            .frame(height: 13)
            .background(QuestionPalette.green.opacity(0.12), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(QuestionPalette.green.opacity(0.45), lineWidth: 1)
            }
            .fixedSize()
    }
}

/// The selected-row look: tone gradient and a glowing 2 pt bar at the left edge.
private struct SelectedBackground: View {
    let tone: RowTone

    var body: some View {
        ZStack(alignment: .leading) {
            LinearGradient(
                colors: [tone.color.opacity(0.30), tone.color.opacity(0.05)], startPoint: .leading, endPoint: .trailing)
            Capsule().fill(tone.color).frame(width: 2).padding(.vertical, 3)
                .shadow(color: tone.color, radius: 4)
        }
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

/// One answer: key, label, optional badge, description. Clicking it answers or picks.
struct QuestionRow: View {
    let number: Int
    let label: String
    let description: String?
    let tone: RowTone
    let height: CGFloat
    var isTinted = true
    var isSelected = false
    var isRecommended = false
    var showsCheck = false
    var labelColor: Color = .white
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                NumberKey(number: number, tone: tone, isTinted: isTinted, isSelected: isSelected)
                Text(label)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(labelColor)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .layoutPriority(1)
                if isRecommended { RecommendedBadge(onSelectedRow: isSelected) }
                if let description, !description.isEmpty {
                    Text(description)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.white.opacity(0.42))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Spacer(minLength: 0)
                if showsCheck {
                    Text("✓").font(.system(size: 11, weight: .bold)).foregroundStyle(QuestionPalette.pageDot)
                }
            }
            .padding(.leading, 6)
            .padding(.trailing, 8)
            .frame(height: height)
            .background {
                if isSelected {
                    SelectedBackground(tone: tone)
                } else if isHovered {
                    RoundedRectangle(cornerRadius: 6, style: .continuous).fill(tone.color.opacity(0.10))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityLabel(isRecommended ? "\(label), recommended" : label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// A row that is a text field: "Something else…" or the plan note.
struct QuestionFieldRow<Trailing: View>: View {
    let number: Int
    let tone: RowTone
    let height: CGFloat
    let placeholder: String
    let fieldID: String
    @Binding var text: String
    var isSelected: Bool
    var focusOnAppear = false
    var onCancel: (() -> Void)? = nil
    let onSubmit: () -> Void
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 7) {
            NumberKey(number: number, tone: tone, isTinted: isSelected, isSelected: isSelected)
            IslandTextField(text: $text, placeholder: placeholder, fieldID: fieldID, onSubmit: onSubmit, onCancel: onCancel,
                isBare: true, focusOnAppear: focusOnAppear)
                .frame(height: height)
            trailing()
        }
        .padding(.leading, 6)
        .padding(.trailing, 4)
        .frame(height: height)
        .background { if isSelected { SelectedBackground(tone: tone) } }
    }
}

/// Green when it can send (spec §3).
struct SubmitButton: View {
    let title: String
    var color: Color = QuestionPalette.green
    let isEnabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(isEnabled ? Color(red: 0.02, green: 0.08, blue: 0.04) : .white.opacity(0.35))
                .padding(.horizontal, 11)
                .frame(height: 20)
                .background(isEnabled ? color : .white.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .fixedSize()
    }
}

/// The 21 pt bottom line: who asked, pages, `Answer in terminal`, and the body's button.
struct QuestionFooter<Trailing: View>: View {
    let context: CardContext
    var pages: (current: Int, count: Int)? = nil
    var onPage: (Int) -> Void = { _ in }
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 6) {
            AgentPet(tool: context.tool, state: .needsInput(prompt: nil), size: 14)
                .accessibilityHidden(true)
            Text(context.title).font(.system(size: 10, weight: .semibold)).foregroundStyle(.white.opacity(0.85))
                .lineLimit(1)
            Text(context.tool.displayName).font(.system(size: 10)).foregroundStyle(.white.opacity(0.5))
                .lineLimit(1).fixedSize()
            if let pages, pages.count > 1 {
                HStack(spacing: 3) {
                    ForEach(0..<pages.count, id: \.self) { index in
                        Circle().fill(index == pages.current ? QuestionPalette.pageDot : .white.opacity(0.25))
                            .frame(width: 4, height: 4)
                            .contentShape(Rectangle().inset(by: -3))
                            .onTapGesture { onPage(index) }
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Question \(pages.current + 1) of \(pages.count)")
            }
            Spacer(minLength: 6)
            if let queue = context.queue {
                Text(queue).font(.system(size: 10, weight: .medium).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.45)).fixedSize()
            }
            Button(action: context.onTerminal) {
                Text("Answer in terminal ↗").font(.system(size: 10, weight: .medium))
                    .foregroundStyle(QuestionPalette.link).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .fixedSize()
            trailing()
        }
        .padding(.leading, 16)
        .frame(height: 21)
    }
}

/// A list that scrolls and fades at the bottom when it holds more than fits.
struct QuestionList<Content: View>: View {
    let overflows: Bool
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 0) { content() }
        }
        .scrollDisabled(!overflows)
        .mask {
            LinearGradient(
                stops: [.init(color: .black, location: 0), .init(color: .black, location: overflows ? 0.75 : 1),
                        .init(color: .black.opacity(overflows ? 0.2 : 1), location: 1)],
                startPoint: .top, endPoint: .bottom)
        }
        .padding(.leading, 10)
    }
}
