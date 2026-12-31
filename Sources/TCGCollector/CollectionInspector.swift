import CatalogueKit
import CollectionKit
import SwiftUI

/// Shows the selected cards and changes them, one or many at once.
struct CollectionInspector: View {
    var model: CollectionModel
    var showDetails: (Printing) -> Void
    @State private var changesOneCopy = false
    @State private var isConfirming = false

    var body: some View {
        let items = model.selected
        VStack(spacing: 0) {
            if items.isEmpty {
                ContentUnavailableView(
                    "Nothing selected", systemImage: "cursorarrow.click",
                    description: Text("Select a card to change it. Hold ⌘ or ⇧ to select more, or press ⌘A for all."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    editor(items).frame(maxWidth: .infinity, alignment: .leading).padding()
                }
            }
            if let message = model.message {
                Divider()
                Label(message.text, systemImage: message.isProblem ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(message.isProblem ? AnyShapeStyle(.orange) : AnyShapeStyle(.primary))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
            }
        }
        .onChange(of: model.selection) { changesOneCopy = false }
    }

    private func editor(_ items: [CollectionItem]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            header(items)
            if items.count == 1, items[0].quantity > 1 {
                Picker("Change", selection: $changesOneCopy) {
                    Text("All \(items[0].quantity) copies").tag(false)
                    Text("One copy").tag(true)
                }
            }
            picker("Condition", items, \.condition, model.game.conditions) { model.setCondition($0, copies: copies) }
            picker("Language", items, \.language, model.game.languages) { model.setLanguage($0, copies: copies) }
            picker("Finish", items, \.finish, finishes(items)) { model.setFinish($0, copies: copies) }
            PlacePicker(places: model.session.places, selection: place(items)) {
                model.setPlace($0, copies: copies)
            }
            paidField
            if items.count == 1 {
                Stepper("Quantity: \(items[0].quantity)", value: Binding {
                    items[0].quantity
                } set: { model.setQuantity($0) }, in: 1...9999)
                ClearableField("Notes", text: Binding {
                    model.notes(for: items[0])
                } set: { model.draftNotes($0, for: items[0]) }, axis: .vertical, onClear: { model.commitDrafts() })
                    .lineLimit(2...6)
                    .onSubmit { model.commitDrafts() }
            }
            Button("Remove from Collection…", role: .destructive) { isConfirming = true }
                .confirmationDialog(removalTitle(items), isPresented: $isConfirming) {
                    Button("Remove", role: .destructive) { model.removeSelected() }
                } message: {
                    Text("You can undo this with ⌘Z until you quit.")
                }
        }
    }

    private var paidField: some View {
        HStack {
            Text("Paid for each")
            ClearableField(model.paidIsMixed ? "Different prices" : "Not set", text: Binding {
                model.paidText
            } set: { model.draftPaid($0, copies: copies) }, onClear: { model.commitDrafts() })
                .onSubmit { model.commitDrafts() }
                .accessibilityLabel("Price paid for each copy")
            Text(model.paidCurrency.symbol)
        }
        .help("Press Return to save, or empty it to remove the price. To change the currency, remove the price, choose € or $ at the top of the window, then type it again.")
    }

    private func place(_ items: [CollectionItem]) -> String? {
        let places = Set(items.map(\.place))
        return places.count == 1 ? places.first : nil
    }

    private var copies: Int? { changesOneCopy ? 1 : nil }

    @ViewBuilder private func header(_ items: [CollectionItem]) -> some View {
        if items.count == 1 {
            let card = items[0].entry.card
            EntryImage(item: items[0]).frame(maxWidth: 220).frame(maxWidth: .infinity)
            Text(card.name).font(.headline)
            Text("\(card.setName), \(card.setCode.uppercased()) \(card.collectorNumber)")
                .foregroundStyle(.secondary)
            Text(price(items[0]))
            if let change = items[0].change { PriceChangeLabel(change: change) }
            if let printing = items[0].card?.printing {
                Button("Card Details") { showDetails(printing) }.help("⌘I")
            }
        } else {
            let totals = CollectionModel.Totals(items, currency: model.session.currency)
            Text("\(totals.cards) cards selected").font(.headline)
            Text(totals.unpriced == 0
                 ? "Worth \(model.session.currency.format(totals.value) as String)"
                 : "Worth \(model.session.currency.format(totals.value) as String), plus \(totals.unpriced) without a price")
            if let change = totals.change { PriceChangeLabel(change: change) }
            Text("Changes apply to all of them.").foregroundStyle(.secondary)
        }
    }

    private func price(_ item: CollectionItem) -> String {
        let currency = model.session.currency
        guard let price = item.price else { return "No price" }
        return item.quantity == 1 ? currency.format(price)
            : "\(currency.format(price) as String) each, \(currency.format(price * item.quantity) as String) in all"
    }

    /// Only finishes that at least one of the cards comes in.
    private func finishes(_ items: [CollectionItem]) -> [Game.Option] {
        model.game.finishes.filter { finish in
            items.contains { $0.card?.printing.finishes.contains(finish.id) ?? true }
        }
    }

    private func picker(
        _ title: String, _ items: [CollectionItem], _ value: KeyPath<CopyDetails, String>,
        _ options: [Game.Option], change: @escaping (String) -> Void
    ) -> some View {
        let values = Set(items.map { $0.entry.details[keyPath: value] })
        let current = values.count == 1 ? values.first : nil
        return Picker(title, selection: Binding { current } set: { if let new = $0 { change(new) } }) {
            if current == nil { Text("Mixed").tag(String?.none) }
            ForEach(options) { Text($0.name).tag(Optional($0.id)) }
            if let current, !options.contains(where: { $0.id == current }) {
                Text(current).tag(Optional(current))
            }
        }
    }

    private func removalTitle(_ items: [CollectionItem]) -> String {
        let cards = items.reduce(0) { $0 + $1.quantity }
        return cards == 1 ? "Remove \(items[0].name)?" : "Remove \(cards) cards?"
    }
}
