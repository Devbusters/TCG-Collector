import AppKit
import CatalogueKit
import CollectionKit
import SwiftUI
import UniformTypeIdentifiers

struct DecksView: View {
    @Bindable var model: DecksModel
    var showDetails: (Printing) -> Void

    var body: some View {
        HSplitView {
            sidebar.frame(minWidth: 210, idealWidth: 250, maxWidth: 320, maxHeight: .infinity)
            Group {
                if let deck = model.open {
                    OpenDeck(model: model, deck: deck, showDetails: showDetails)
                } else {
                    ContentUnavailableView {
                        Label("No decks yet", systemImage: "rectangle.stack")
                    } description: {
                        Text("Build one, or paste a list to see which cards you're missing.")
                    } actions: {
                        Button("New Deck…") { model.startCreating() }
                    }
                }
            }
            .frame(minWidth: 540, maxWidth: .infinity, maxHeight: .infinity)
        }
        .task(id: model.source) { await model.refresh() }
        .task(id: model.pictureSource) { await model.refreshPictures() }
        .sheet(item: $model.creating) { new in
            NewDeckView(model: new) { model.create($0) }
        }
        .sheet(item: $model.shoppingList) { ShoppingListView(model: $0) }
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            List(model.decks, selection: $model.openID) { deck in
                HStack {
                    DeckPicture(printing: model.pictures[deck.id])
                    VStack(alignment: .leading) {
                        Text(deck.name).lineLimit(1)
                        Text(["\(deck.count(.commander, .main)) cards",
                              deck.format.isEmpty ? nil : model.session.game.name(ofFormat: deck.format)]
                            .compactMap { $0 }.joined(separator: ", "))
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .tag(deck.id)
            }
            Divider()
            Button("New Deck…", systemImage: "plus") { model.startCreating() }
                .buttonStyle(.borderless)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
        }
    }
}

private struct OpenDeck: View {
    @Bindable var model: DecksModel
    var deck: Deck
    var showDetails: (Printing) -> Void
    @State private var isRenaming = false
    @State private var isDeleting = false
    @State private var hasCopied = false

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                header
                AddToDeck(model: model)
            }
            .padding()
            Divider()
            cards.frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            footer.padding(10)
        }
        .onChange(of: deck) { hasCopied = false }
    }

    private var header: some View {
        HStack {
            Text(deck.name).font(.title2.bold()).lineLimit(1)
            Button { isRenaming = true } label: {
                Label("Rename Deck", systemImage: "pencil").labelStyle(.iconOnly)
            }
            .buttonStyle(.borderless)
            .help("Rename this deck")
            .popover(isPresented: $isRenaming) {
                PlaceName(title: "New name for the deck", name: deck.name, button: "Rename") {
                    isRenaming = false
                    model.rename($0)
                }
            }
            Spacer()
            FormatPicker(game: model.session.game, format: Binding { deck.format } set: { model.setFormat($0) })
            Button(hasCopied ? "Copied" : "Copy as Text") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(model.text, forType: .string)
                hasCopied = true
            }
            .disabled(deck.cards.isEmpty)
            .help("Copy the deck in MTG Arena's format, which most sites read")
            Menu {
                Button("Save as File…") { save() }
                Button("Duplicate") { model.duplicate() }
                Divider()
                Button("Delete…", role: .destructive) { isDeleting = true }
            } label: {
                Label("More", systemImage: "ellipsis.circle").labelStyle(.iconOnly)
            }
            .menuIndicator(.hidden)
            .fixedSize()
            .confirmationDialog("Delete \(deck.name)?", isPresented: $isDeleting) {
                Button("Delete", role: .destructive) { model.delete() }
            } message: {
                Text("Your collection stays as it is. You can undo this with ⌘Z until you quit.")
            }
        }
    }

    @ViewBuilder private var cards: some View {
        if deck.cards.isEmpty {
            ContentUnavailableView(
                "This deck is empty", systemImage: "rectangle.stack",
                description: Text("Type a card's name above and press Return to add it."))
        } else {
            List(selection: $model.selection) {
                ForEach(model.sections) { section in
                    Section("\(section.title) (\(section.count))") {
                        ForEach(section.rows) { row in
                            DeckRow(model: model, row: row, showDetails: showDetails).tag(row.id)
                        }
                    }
                }
            }
            .contextMenu(forSelectionType: String.self) { _ in } primaryAction: { _ in
                if let printing = model.selectedPrinting { showDetails(printing) }
            }
        }
    }

    private var footer: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                if let message = model.message {
                    Label(message.text, systemImage: message.isProblem ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(message.isProblem ? AnyShapeStyle(.orange) : AnyShapeStyle(.primary))
                }
                if model.hasLoaded {
                    Text(model.summary).fixedSize(horizontal: false, vertical: true)
                    if model.problems > 0 {
                        Text("\(model.problems) \(model.problems == 1 ? "card isn't" : "cards aren't") allowed in \(model.session.game.name(ofFormat: deck.format)).")
                            .foregroundStyle(.orange)
                    }
                } else {
                    Text("Checking your collection…").foregroundStyle(.secondary)
                }
            }
            Spacer()
            Toggle("Leave out cards in other decks", isOn: $model.leavesOutUsed)
                .help("Don't count copies that your other decks need")
            Button("List Missing Cards…") { model.openShoppingList() }
                .disabled(!model.hasLoaded || model.missing == 0)
                .help("Prices for the missing cards, and a list to paste into a shop")
        }
    }

    private func save() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "\(deck.name.replacing("/", with: "-")).txt"
        let text = model.text + "\n"
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do { try Data(text.utf8).write(to: url, options: .atomic) } catch { NSAlert(error: error).runModal() }
        }
    }
}

private struct FormatPicker: View {
    var game: Game
    @Binding var format: String

    var body: some View {
        Picker("Format", selection: $format) {
            Text("Any format").tag("")
            Divider()
            ForEach(game.formats) { Text($0.name).tag($0.id) }
        }
        .labelsHidden()
        .fixedSize()
        .help("Points out cards this format doesn't allow")
    }
}

private struct AddToDeck: View {
    @Bindable var model: DecksModel

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                ClearableField("Add a card by name, or with filters (t:elf c:g)", text: $model.addText)
                    .onSubmit { Task { await model.addFirst() } }
                SearchHelpButton()
                Picker("Add to", selection: $model.addBoard) {
                    ForEach([Deck.Board.main, .side, .commander, .maybe]) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
                .help("Where new cards go")
                Toggle("Only cards I own", isOn: $model.addsOnlyOwned)
            }
            if !model.addText.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(model.found) { printing in
                        Button { model.add(printing) } label: {
                            HStack {
                                Text(printing.name)
                                if printing.id == model.found.first?.id {
                                    Text("Return").font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "plus.circle")
                            }
                            .padding(.vertical, 3).padding(.horizontal, 7)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                    if model.found.isEmpty { Text("No cards found").foregroundStyle(.secondary).padding(7) }
                }
                .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 6))
            }
        }
    }
}

extension Deck.Board {
    var title: String {
        switch self {
        case .commander: "Commander"
        case .main: "Main deck"
        case .side: "Sideboard"
        case .maybe: "Maybeboard"
        }
    }
}

private struct DeckRow: View {
    var model: DecksModel
    var row: DecksModel.Row
    var showDetails: (Printing) -> Void

    var body: some View {
        HStack(spacing: 10) {
            Stepper(value: Binding { row.card.quantity } set: { model.setQuantity($0, of: row) }, in: 0...999) {
                Text(row.card.quantity.formatted()).monospacedDigit().frame(width: 26, alignment: .trailing)
            }
            .fixedSize()
            .accessibilityLabel("Copies of \(row.card.name)")
            if let printing = row.shown?.printing { CardImage(printing: printing).frame(width: 32) }
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(row.card.name).lineLimit(1)
                    if let cost = row.facts?.manaCost, !cost.isEmpty { SymbolText(text: cost, size: 11) }
                }
                if let problem = row.problem {
                    Text(problem).font(.caption).foregroundStyle(.orange)
                } else if let asked = row.card.printingID, let shown = row.shown, shown.id == asked {
                    Text("\(shown.printing.setCode.uppercased()) \(shown.printing.collectorNumber)")
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                status
                if !row.places.isEmpty {
                    Text("In \(row.places.joined(separator: ", "))")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Text(row.price.map { $0.text(game: model.session.game, currency: model.session.currency) } ?? "No price")
                .monospacedDigit()
                .foregroundStyle(row.price == nil ? .secondary : .primary)
                .frame(width: 100, alignment: .trailing)
                .help(row.card.printingID == nil ? "The cheapest printing" : "This printing")
            Menu {
                if let printing = row.shown?.printing { Button("Card Details") { showDetails(printing) } }
                ForEach(Deck.Board.allCases.filter { $0 != row.card.board }) { board in
                    Button("Move to \(board.title)") { model.move(row, to: board) }
                }
                if model.open?.pictureCardID == row.card.cardID {
                    Button("Choose the Deck's Picture for Me") { model.setPicture(nil) }
                } else {
                    Button("Use as the Deck's Picture") { model.setPicture(row) }
                }
                Divider()
                Button("Take Out", role: .destructive) { model.setQuantity(0, of: row) }
            } label: {
                Label("Change \(row.card.name)", systemImage: "ellipsis.circle").labelStyle(.iconOnly)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
    }

    @ViewBuilder private var status: some View {
        if row.facts == nil {
            Text(model.hasLoaded ? "Not in the catalogue" : " ").foregroundStyle(.secondary)
        } else if row.have >= row.card.quantity {
            Label("Have \(row.card.quantity == 1 ? "it" : "all")", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        } else {
            Text(row.have == 0 ? "Missing" : "Have \(row.have) of \(row.card.quantity)")
                .fontWeight(.semibold)
                .foregroundStyle(row.card.board == .maybe ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
        }
    }
}

private struct NewDeckView: View {
    @Bindable var model: NewDeckModel
    var create: (Deck) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("New Deck").font(.title2.bold())
            HStack {
                ClearableField("Name", text: $model.name, startsFocused: true)
                FormatPicker(game: model.game, format: $model.format)
            }
            HStack {
                Text("Paste a list, or leave this empty to start from nothing.")
                Spacer()
                if !model.text.isEmpty { Button("Clear") { model.text = "" } }
                Button("Choose File…") { choose() }
            }
            TextEditor(text: $model.text)
                .font(.body.monospaced())
                .overlay(alignment: .topLeading) {
                    if model.text.isEmpty {
                        Text("4 Lightning Bolt\n1 Sol Ring (C21) 263\n\nSideboard\n2 Negate")
                            .font(.body.monospaced()).foregroundStyle(.tertiary)
                            .padding(.leading, 5).allowsHitTesting(false)
                    }
                }
                .padding(4)
                .background(Color(nsColor: .textBackgroundColor), in: .rect(cornerRadius: 6))
                .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.separator).allowsHitTesting(false) }
            status
            if !model.unknown.isEmpty {
                List(Array(model.unknown.enumerated()), id: \.offset) { Text($0.element) }
                    .listStyle(.bordered)
                    .frame(height: 100)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Create Deck") {
                    create(model.deck)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(model.isReading)
            }
        }
        .padding(20)
        .frame(width: 560, height: 560)
    }

    @ViewBuilder private var status: some View {
        if let problem = model.problem {
            Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        } else if model.isReading {
            Text("Looking the cards up…").foregroundStyle(.secondary)
        } else if !model.unknown.isEmpty {
            Label("Found \(model.count) cards. No card was found for these lines, so they're left out:",
                  systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        } else if model.count > 0 {
            Label("Found all \(model.count) cards", systemImage: "checkmark.circle.fill")
        } else {
            Text(" ")
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText]
        panel.message = "Choose a deck list saved as text."
        panel.begin { response in
            if response == .OK, let url = panel.url { model.open(url) }
        }
    }
}
