import CollectionKit
import SwiftUI

/// The menus. Every choice on the add screen has a shortcut. ⌘ sets what new cards get, and
/// ⌥⌘ corrects the card just added.
///
/// Items are always enabled and have fixed names. macOS updates both late, which leaves shortcuts
/// dead just after a card is added. Each action checks what applies when it runs instead.
struct WorkspaceCommands: Commands {
    var app: AppModel

    /// Nil while a card's details are open, because they cover the cards the menus change.
    private var workspace: Workspace? {
        app.workspace?.detail == nil ? app.workspace : nil
    }

    /// Nil on other screens, so their shortcuts can't change cards that aren't in view.
    private var adding: AddCardsModel? {
        workspace?.screen == .add ? workspace?.addCards : nil
    }

    var body: some Commands {
        CommandGroup(replacing: .undoRedo) {
            Button("Undo") { undo() }.keyboardShortcut("z")
        }
        CommandGroup(before: .toolbar) {
            Button("Add Cards") { workspace?.screen = .add }.keyboardShortcut("n")
            Button("Collection") { workspace?.screen = .collection }.keyboardShortcut("b")
            Button("Card Details") { workspace?.showSelectedDetails() }.keyboardShortcut("i")
            Divider()
        }
        CommandMenu("New Cards") {
            Button("Lock or Unlock Set") { adding?.toggleSetLock() }.keyboardShortcut("l")
            Divider()
            conditions(modifiers: .command) { adding?.defaults.condition = $0 }
            Divider()
            Button("Next Finish") {
                guard let adding else { return }
                adding.defaults.finish = adding.finish(
                    after: adding.defaults.finish, in: adding.game.finishes.map(\.id))
            }
            .keyboardShortcut("f")
            Button("Next Language") {
                guard let adding else { return }
                adding.defaults.language = adding.language(after: adding.defaults.language)
            }
            .keyboardShortcut("g")
        }
        CommandMenu("Last Card") {
            Button("Add Another Copy") { adding?.repeatLast() }.keyboardShortcut("d")
            Divider()
            conditions(modifiers: [.command, .option]) { condition in
                adding?.changeLast { $0.condition = condition }
            }
            Divider()
            Button("Next Finish") {
                guard let adding, let last = adding.recent.first else { return }
                adding.changeLast {
                    $0.finish = adding.finish(after: $0.finish, in: last.printing.finishes)
                }
            }
            .keyboardShortcut("f", modifiers: [.command, .option])
            Button("Next Language") {
                guard let adding else { return }
                adding.changeLast { $0.language = adding.language(after: $0.language) }
            }
            .keyboardShortcut("g", modifiers: [.command, .option])
        }
    }

    private func conditions(
        modifiers: EventModifiers, choose: @escaping (String) -> Void
    ) -> some View {
        ForEach(Array(Game.magic.conditions.enumerated()), id: \.element.id) { index, condition in
            Button(condition.name) { choose(condition.id) }
                .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: modifiers)
        }
    }

    /// Text being edited on the collection screen has its own undo, which goes first.
    private func undo() {
        guard let workspace else { return }
        if workspace.screen == .collection,
           let text = NSApp.keyWindow?.firstResponder as? NSTextView,
           let manager = text.undoManager, manager.canUndo {
            manager.undo()
        } else {
            workspace.undo()
        }
    }
}
