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

    override var canBecomeKey: Bool { acceptsKeyboard }

    /// A text field was clicked: take the keyboard without activating the app (the panel is
    /// non-activating, so the frontmost app stays frontmost).
    func beginTextInput() {
        acceptsKeyboard = true
        if !isKeyWindow { makeKey() }
    }

    /// Another app took the keyboard (a click elsewhere): stop editing, so the next click on a
    /// field reaches the field itself and asks for the keyboard again.
    override func resignKey() {
        super.resignKey()
        acceptsKeyboard = false
        if firstResponder is NSText { makeFirstResponder(nil) }
    }

    /// Editing ended or the field went away: give the keyboard back to the frontmost app.
    func endTextInput() {
        guard acceptsKeyboard else { return }
        acceptsKeyboard = false
        guard isKeyWindow else { return }
        makeFirstResponder(nil)
        // The app never became active, so the frontmost app is the one that had the keyboard.
        if let app = NSWorkspace.shared.frontmostApplication, app != NSRunningApplication.current {
            app.activate()
        }
    }
    override var canBecomeMain: Bool { false }

    /// AppKit normally pushes windows below the menu bar; the island must reach the top edge.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}
