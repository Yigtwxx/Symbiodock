import AppKit

/// A transparent panel that covers a whole display, above the menu bar. It takes the
/// keyboard only while one of the island's text fields is being edited.
final class OverlayPanel: NSPanel {
    init(screenFrame: CGRect) {
        super.init(
            contentRect: screenFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        ignoresMouseEvents = true
        // Assumption: this lets mouse-moved events reach the local monitor while the pointer
        // is on the island. Delivery to a non-key panel is not guaranteed, so the controller
        // also polls the pointer while the panel accepts mouse events (safety net).
        acceptsMouseMovedEvents = true
        isMovable = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
    }

    /// True only while a text field on the island is being edited.
    private var acceptsKeyboard = false
    /// The app that had the keyboard when editing began (never ourselves).
    private var appBeforeEditing: NSRunningApplication?
    /// Called once editing has ended and the keyboard was handed back.
    var onTextInputEnded: () -> Void = {}

    override var canBecomeKey: Bool { acceptsKeyboard }

    /// Whether a field is being edited (the island must stay open meanwhile).
    var isEditingText: Bool { acceptsKeyboard }

    /// A text field was clicked: take the keyboard without activating the app (the panel is
    /// non-activating, so the frontmost app stays frontmost).
    func beginTextInput() {
        if !acceptsKeyboard {
            let front = NSWorkspace.shared.frontmostApplication
            appBeforeEditing = front == NSRunningApplication.current ? nil : front
        }
        acceptsKeyboard = true
        if !isKeyWindow { makeKey() }
    }

    /// Another app took the keyboard (a click elsewhere): stop editing, so the next click on a
    /// field reaches the field itself and asks for the keyboard again.
    override func resignKey() {
        super.resignKey()
        let wasEditing = acceptsKeyboard
        acceptsKeyboard = false
        if firstResponder is NSText { makeFirstResponder(nil) }
        if wasEditing { onTextInputEnded() }
    }

    /// Editing ended or the field went away: give the keyboard back to the app that had it.
    ///
    /// The panel is non-activating, so its app never became active and `activate()` on the
    /// frontmost app alone may do nothing while this panel stays the key window. Taking the
    /// panel out of the window list and putting it back (same level, same click-through
    /// state) makes the window server pick the active app's window as key again.
    func endTextInput() {
        guard acceptsKeyboard else { return }
        acceptsKeyboard = false
        let previous = appBeforeEditing
        appBeforeEditing = nil
        if isKeyWindow {
            makeFirstResponder(nil)
            resignKey()
            orderOut(nil)
            orderFrontRegardless()
        }
        if let previous, !previous.isTerminated { previous.activate() }
        onTextInputEnded()
    }
    override var canBecomeMain: Bool { false }

    /// AppKit normally pushes windows below the menu bar; the island must reach the top edge.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}
