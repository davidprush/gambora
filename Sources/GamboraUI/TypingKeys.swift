import AppKit

/// Menu shortcuts without a modifier, such as F and 1 to 5, must never take a letter from a text field.
/// The menu switches them off while something is typed. This makes sure of it even before the menu has caught up.
@MainActor
public enum TypingKeys {
    private static var monitor: Any?

    public static func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated { deliver(event, to: event.window?.firstResponder) } ? nil : event
        }
    }

    /// Hands a plain letter or digit straight to the text being edited. Returns false for every other key.
    static func deliver(_ event: NSEvent, to responder: NSResponder?) -> Bool {
        guard event.modifierFlags.isDisjoint(with: [.command, .control, .option]), let text = responder as? NSTextView, text.isEditable,
              let characters = event.charactersIgnoringModifiers, characters.count == 1, let key = characters.first, key.isLetter || key.isNumber else { return false }
        text.keyDown(with: event)
        return true
    }
}
