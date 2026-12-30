import SwiftUI

/// Every choice on the add screen, with a shortcut. ⌘ sets what new cards get, and ⌥⌘ corrects
/// the card just added.
struct AddCardsCommands: Commands {
    var model: AddCardsModel?

    var body: some Commands {
        CommandGroup(replacing: .undoRedo) {
            Button("Undo Last Card") { model?.undoLast() }
                .keyboardShortcut("z")
                .disabled(hasNoLast)
        }
        CommandMenu("New Cards") {
            Button(model?.lockedSet == nil ? "Lock Set" : "Unlock Set") { model?.toggleSetLock() }
                .keyboardShortcut("l")
            Divider()
            conditions(modifiers: .command) { model?.defaults.condition = $0 }
            Divider()
            Button("Next Finish") {
                guard let model else { return }
                model.defaults.finish = model.finish(
                    after: model.defaults.finish, in: model.game.finishes.map(\.id))
            }
            .keyboardShortcut("f")
            Button("Next Language") {
                guard let model else { return }
                model.defaults.language = model.language(after: model.defaults.language)
            }
            .keyboardShortcut("g")
        }
        CommandMenu("Last Card") {
            Group {
                Button("Add Another Copy") { model?.repeatLast() }
                    .keyboardShortcut("d")
                Divider()
                conditions(modifiers: [.command, .option]) { condition in
                    model?.changeLast { $0.condition = condition }
                }
                Divider()
                Button("Next Finish") {
                    guard let model, let last = model.recent.first else { return }
                    model.changeLast {
                        $0.finish = model.finish(after: $0.finish, in: last.printing.finishes)
                    }
                }
                .keyboardShortcut("f", modifiers: [.command, .option])
                Button("Next Language") {
                    guard let model else { return }
                    model.changeLast { $0.language = model.language(after: $0.language) }
                }
                .keyboardShortcut("g", modifiers: [.command, .option])
            }
            .disabled(hasNoLast)
        }
    }

    private var hasNoLast: Bool { model?.recent.isEmpty ?? true }

    private func conditions(
        modifiers: EventModifiers, choose: @escaping (String) -> Void
    ) -> some View {
        ForEach(Array((model?.game.conditions ?? []).enumerated()), id: \.element.id) { index, condition in
            Button(condition.name) { choose(condition.id) }
                .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: modifiers)
        }
    }
}
