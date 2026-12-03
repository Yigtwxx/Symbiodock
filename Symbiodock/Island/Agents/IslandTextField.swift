import AppKit
import SwiftUI

/// A single-line field on the island. The panel takes the keyboard only while it is being
/// edited (`OverlayPanel.beginTextInput`) and gives it back when editing ends or the field
/// goes away. A press on it never drags the island.
struct IslandTextField: View {
    @Binding var text: String
    let placeholder: String
    /// Names the field's no-drag rect.
    let fieldID: String
    var onSubmit: () -> Void = {}
    /// Runs after Esc has given the keyboard back (the field is usually removed by it).
    var onCancel: (() -> Void)? = nil
    /// No well and no border: for a field that sits inside a row.
    var isBare = false
    /// Takes the keyboard when it appears, the way a click on it would.
    var focusOnAppear = false

    @Environment(IslandGeometry.self) private var geometry: IslandGeometry?

    var body: some View {
        TextFieldRepresentable(
            text: $text, placeholder: placeholder, onSubmit: onSubmit, onCancel: onCancel,
            focusOnAppear: focusOnAppear)
            // One line tall, centred in whatever height the caller gives the field.
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, isBare ? 0 : 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                if !isBare { RoundedRectangle(cornerRadius: 6, style: .continuous).fill(QuestionStyle.well) }
            }
            .overlay {
                if !isBare {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(.white.opacity(0.1), lineWidth: 1)
                }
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

struct TextFieldRepresentable: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let onSubmit: () -> Void
    var onCancel: (() -> Void)?
    var focusOnAppear = false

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
        if focusOnAppear {
            // The view is in a window on the next turn; then take the keyboard like a click.
            DispatchQueue.main.async { [weak field] in
                guard let field, let window = field.window else { return }
                (window as? OverlayPanel)?.beginTextInput()
                window.makeFirstResponder(field)
            }
        }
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
                parent.onCancel?()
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
