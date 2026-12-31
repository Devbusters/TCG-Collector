import AppKit
import SwiftUI

/// A text field that keeps its focus and passes the arrow keys and Return on, so cards can be
/// picked and added without leaving it.
struct SearchField: NSViewRepresentable {
    enum Key { case up, down, left, right, submit, cancel }

    @Binding var text: String
    var prompt: String
    /// Returns whether it handled the key. If not, the field does what it normally would.
    var onKey: (Key) -> Bool

    func makeNSView(context: Context) -> NSTextField {
        let field = FocusedTextField()
        field.delegate = context.coordinator
        // A cell of our own starts as a label.
        field.isEditable = true
        field.isSelectable = true
        field.isBezeled = true
        field.drawsBackground = true
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.font = .systemFont(ofSize: 18)
        field.bezelStyle = .roundedBezel
        field.controlSize = .large
        field.isAutomaticTextCompletionEnabled = false
        field.setAccessibilityLabel("Find a card to add")
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text { field.stringValue = text }
        field.placeholderString = prompt
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: SearchField

        init(parent: SearchField) { self.parent = parent }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            parent.text = field.stringValue
        }

        func control(
            _ control: NSControl, textView: NSTextView, doCommandBy selector: Selector
        ) -> Bool {
            // While an accent or character is being composed, the keys belong to that.
            guard !textView.hasMarkedText() else { return false }
            let key: Key? = switch selector {
            case #selector(NSResponder.moveUp(_:)): .up
            case #selector(NSResponder.moveDown(_:)): .down
            case #selector(NSResponder.moveLeft(_:)): .left
            case #selector(NSResponder.moveRight(_:)): .right
            case #selector(NSResponder.insertNewline(_:)): .submit
            case #selector(NSResponder.cancelOperation(_:)): .cancel
            default: nil
            }
            guard let key else { return false }
            // Holding Return down would otherwise add a picked card again and again.
            if key == .submit, NSApp.currentEvent?.type == .keyDown,
               NSApp.currentEvent?.isARepeat == true { return true }
            guard parent.onKey(key) else { return false }
            // Show the result now. Waiting for the next view update would let a quick
            // keystroke land after the text of the card that was just added.
            if textView.string != parent.text {
                (control as? NSTextField)?.stringValue = parent.text
                textView.string = parent.text
            }
            return true
        }
    }
}

/// Leaves room at the end for a clear button.
private final class RoomyCell: NSTextFieldCell {
    override func drawingRect(forBounds rect: NSRect) -> NSRect {
        var area = super.drawingRect(forBounds: rect)
        area.size.width -= 24
        return area
    }
}

private final class FocusedTextField: NSTextField {
    override class var cellClass: AnyClass? {
        get { RoomyCell.self }
        set {}
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.makeFirstResponder(self)
    }
}
