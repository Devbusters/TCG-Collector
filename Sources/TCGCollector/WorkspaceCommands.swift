import AppKit
import CollectionKit
import SwiftUI
import UniformTypeIdentifiers

/// The menus. Every choice on the All Cards screen has a shortcut. ⌘ sets what new cards get, and
/// ⌥⌘ corrects the card just added.
///
/// Items are always enabled and have fixed names. macOS updates both late, which leaves shortcuts
/// dead just after a card is added. Each action checks what applies when it runs instead.
struct WorkspaceCommands: Commands {
    var app: AppModel

    /// Nil while a sheet is open, because it covers the cards the menus change.
    private var workspace: Workspace? {
        guard let workspace = app.workspace, workspace.detail == nil,
              workspace.importing == nil,
              workspace.sets.shoppingList == nil,
              workspace.decks.shoppingList == nil, workspace.decks.creating == nil else { return nil }
        return workspace
    }

    /// Nil on other screens, so their shortcuts can't change cards that aren't in view.
    private var adding: AddCardsModel? {
        workspace?.screen == .add ? workspace?.addCards : nil
    }

    var body: some Commands {
        CommandGroup(replacing: .undoRedo) {
            Button("Undo") { undo() }.keyboardShortcut("z")
        }
        CommandGroup(replacing: .importExport) {
            Button("Import Cards from CSV…") { workspace?.chooseImport() }
                .keyboardShortcut("i", modifiers: [.command, .shift])
            Button("Export Collection as CSV…") { export() }.keyboardShortcut("e")
        }
        CommandGroup(before: .toolbar) {
            Button("All Cards") { workspace?.screen = .add }.keyboardShortcut("n")
            Button("Collection") { workspace?.screen = .collection }.keyboardShortcut("b")
            Button("Decks") { workspace?.screen = .decks }
                .keyboardShortcut("d", modifiers: [.command, .shift])
            Button("Finance") { workspace?.screen = .finance }
                .keyboardShortcut("f", modifiers: [.command, .shift])
            Button("Card Details") { workspace?.showSelectedDetails() }.keyboardShortcut("i")
            Divider()
            Button("Bigger Cards") { workspace?.session.zoom(by: CardSize.step) }
                .keyboardShortcut("+")
            Button("Smaller Cards") { workspace?.session.zoom(by: -CardSize.step) }
                .keyboardShortcut("-")
            Button("Usual Card Size") { workspace?.session.cardWidth = CardSize.usual }
                .keyboardShortcut("0")
            Divider()
            Button("Update Prices and Cards") { Task { await app.updateCatalogue() } }
                .keyboardShortcut("u")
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
            Divider()
            Button("Set Price Paid…") { adding?.pricing = adding?.recent.first?.id }
                .keyboardShortcut("p", modifiers: [.command, .option])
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

    private func export() {
        guard let workspace else { return }
        workspace.collection.commitDrafts()
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        let day = Date.now.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())
        panel.nameFieldStringValue = "TCG Collection \(day).csv"
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try Data(workspace.session.csv().utf8).write(to: url, options: .atomic)
            } catch {
                NSAlert(error: error).runModal()
            }
        }
    }

    /// Text being edited outside the All Cards screen has its own undo, which goes first.
    private func undo() {
        guard let workspace else { return }
        if workspace.screen != .add,
           let text = NSApp.keyWindow?.firstResponder as? NSTextView,
           let manager = text.undoManager, manager.canUndo {
            manager.undo()
        } else {
            workspace.undo()
        }
    }
}

extension Workspace {
    /// Asks for a file to import.
    func chooseImport() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.commaSeparatedText, .tabSeparatedText, .plainText]
        panel.message = "Choose a CSV file exported from ManaBox, Moxfield or another app."
        panel.prompt = "Choose"
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            self?.startImport(of: url)
        }
    }
}
