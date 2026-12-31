import CatalogueKit
import CollectionKit
import SwiftUI

struct CollectionView: View {
    @Bindable var model: CollectionModel
    var sets: SetsModel
    var addCards: () -> Void
    var importCards: () -> Void
    var showDetails: (Printing) -> Void

    var body: some View {
        if model.layout == .sets {
            VStack(spacing: 0) {
                HStack {
                    Spacer()
                    LayoutPicker(model: model)
                }
                .padding()
                SetsView(model: sets, showDetails: showDetails)
            }
        } else {
            cards
        }
    }

    private var cards: some View {
        HSplitView {
            VStack(spacing: 0) {
                CollectionBar(model: model)
                Divider()
                content.frame(maxWidth: .infinity, maxHeight: .infinity)
                Divider()
                HStack {
                    Text(summary)
                        .help("Prices are estimates from Scryfall, \(model.catalogue.info.sourceDate.dayText). They don't allow for condition or language.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if model.layout == .images { CardSizeSlider(session: model.session) }
                }
                .padding(8)
            }
            .frame(minWidth: 480, maxWidth: .infinity, maxHeight: .infinity)
            CollectionInspector(model: model, showDetails: showDetails)
                .frame(minWidth: 260, idealWidth: 300, maxWidth: 420, maxHeight: .infinity)
        }
        .task(id: model.session.revision) { await model.refresh() }
        .task(id: model.session.currency) { await model.refresh() }
    }

    @ViewBuilder private var content: some View {
        if !model.hasLoaded {
            ProgressView()
        } else if model.items.isEmpty {
            ContentUnavailableView {
                Label("Your collection is empty", systemImage: "rectangle.stack")
            } actions: {
                Button("Add Cards", action: addCards)
                Button("Import from CSV…", action: importCards)
            }
        } else if model.visible.isEmpty {
            ContentUnavailableView {
                Label("No cards match", systemImage: "magnifyingglass")
            } actions: {
                Button("Show All Cards") { model.showAll() }
            }
        } else if model.layout == .table {
            CollectionTable(model: model, showDetails: showDetails)
        } else {
            CollectionGrid(model: model, showDetails: showDetails)
        }
    }

    private var summary: String {
        func describe(_ totals: CollectionModel.Totals) -> String {
            let cards = "\(totals.cards.formatted()) \(totals.cards == 1 ? "card" : "cards"), \(totals.printings.formatted()) different"
            if totals.unpriced == totals.cards { return "\(cards), none with a price" }
            let value = "\(cards), worth \(model.session.currency.format(totals.value) as String)"
            return totals.unpriced == 0 ? value : "\(value) plus \(totals.unpriced.formatted()) without a price"
        }
        let shown = model.isFiltered ? model.visibleTotals : model.totals
        let change = shown.change.map {
            " \($0.text) since you bought them, counting \(shown.compared.formatted()) of \(shown.cards.formatted())."
        } ?? ""
        return (model.isFiltered
            ? "Showing \(describe(model.visibleTotals)). The whole collection is \(describe(model.totals))."
            : describe(model.totals) + ".") + change
    }
}

private struct LayoutPicker: View {
    @Bindable var model: CollectionModel

    var body: some View {
        Picker("View", selection: $model.layout) {
            Text("Images").tag(CollectionModel.Layout.images)
            Text("Table").tag(CollectionModel.Layout.table)
            Text("Sets").tag(CollectionModel.Layout.sets)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
    }
}

private struct CollectionBar: View {
    @Bindable var model: CollectionModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                ClearableField("Search by name, set, type, place or notes, or with filters (t:elf eur>5)",
                               text: $model.searchText)
                SearchHelpButton(isCollection: true)
                Menu("Sort") {
                    Picker("Sort by", selection: sort) {
                        ForEach(Sort.allCases) { Text($0.rawValue).tag(Optional($0)) }
                    }
                    .pickerStyle(.inline)
                }
                .fixedSize()
                LayoutPicker(model: model)
            }
            HStack {
                filter("Set", $model.filters.setCode, model.ownedSets.map { ($0.code, $0.name) })
                filter("Colour", $model.filters.color, CollectionFilters.Color.allCases.map { ($0, $0.name) })
                filter("Rarity", $model.filters.rarity, CollectionItem.rarities.map { ($0, $0.capitalized) })
                filter("Condition", $model.filters.condition, model.game.conditions.map { ($0.id, $0.name) })
                filter("Language", $model.filters.language, model.game.languages.map { ($0.id, $0.name) })
                filter("Finish", $model.filters.finish, model.game.finishes.map { ($0.id, $0.name) })
                filter("Place", $model.filters.place,
                       (model.session.places.isEmpty ? [] : [("", "No place")])
                           + model.session.places.map { ($0, $0) })
                if let place = model.filters.place, !place.isEmpty { RenameButton(model: model, place: place) }
            }
            if model.isPreparingSearch {
                Text("Getting the card data ready to search…").foregroundStyle(.secondary)
            } else if !model.searchProblems.isEmpty {
                Label(model.searchProblems.joined(separator: " "), systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
        }
        .padding()
    }

    private func filter<Value: Hashable>(
        _ name: String, _ selection: Binding<Value?>, _ options: [(Value, String)]
    ) -> some View {
        Picker(name, selection: selection) {
            // Shows the filter's name while it's off.
            Text(selection.wrappedValue == nil ? name : "Any \(name.lowercased())").tag(Value?.none)
            Divider()
            ForEach(options, id: \.0) { Text($0.1).tag(Optional($0.0)) }
        }
        .labelsHidden()
    }

    private enum Sort: String, CaseIterable, Identifiable {
        case newest = "Recently Added"
        case name = "Name"
        case set = "Set and Number"
        case rarity = "Rarity"
        case condition = "Condition"
        case quantity = "Quantity"
        case price = "Price"
        case change = "Gain Since Bought"
        var id: Self { self }

        var order: KeyPathComparator<CollectionItem> {
            switch self {
            case .newest: KeyPathComparator(\.addedAt, order: .reverse)
            case .name: KeyPathComparator(\.name)
            case .set: KeyPathComparator(\.setAndNumber, comparator: String.StandardComparator.lexical)
            case .rarity: KeyPathComparator(\.rarityRank, order: .reverse)
            case .condition: KeyPathComparator(\.conditionRank)
            case .quantity: KeyPathComparator(\.quantity, order: .reverse)
            case .price: KeyPathComparator(\.priceRank, order: .reverse)
            case .change: KeyPathComparator(\.changeRank, order: .reverse)
            }
        }
    }

    private var sort: Binding<Sort?> {
        Binding {
            Sort.allCases.first { [$0.order] == model.sortOrder }
        } set: {
            if let sort = $0 { model.sortOrder = [sort.order] }
        }
    }
}

private struct RenameButton: View {
    var model: CollectionModel
    var place: String
    @State private var isNaming = false

    var body: some View {
        Button { isNaming = true } label: {
            Label("Rename \(place)", systemImage: "pencil").labelStyle(.iconOnly)
        }
        .help("Rename \(place)")
        .popover(isPresented: $isNaming) {
            PlaceName(title: "New name for \(place)", name: place, button: "Rename") {
                isNaming = false
                model.renamePlace(place, to: $0)
            }
        }
    }
}

private struct CollectionTable: View {
    @Bindable var model: CollectionModel
    var showDetails: (Printing) -> Void

    var body: some View {
        Table(model.visible, selection: $model.selection, sortOrder: $model.sortOrder) {
            TableColumn("Name", value: \.name).width(min: 140, ideal: 200)
            TableColumn("Set", value: \.setAndNumber, comparator: String.StandardComparator.lexical) { item in
                Text("\(item.entry.card.setCode.uppercased()) \(item.entry.card.collectorNumber)")
                    .monospacedDigit()
                    .help(item.entry.card.setName)
            }
            .width(min: 70, ideal: 90)
            TableColumn("Quantity", value: \.quantity) { Text($0.quantity.formatted()).monospacedDigit() }
                .width(min: 50, ideal: 60)
            TableColumn("Price", value: \.priceRank) { item in
                Text(model.session.currency.format(item.price))
                    .monospacedDigit()
                    .foregroundStyle(item.price == nil ? .secondary : .primary)
            }
            .width(min: 60, ideal: 80)
            TableColumn("Change", value: \.changeRank) { item in
                if let change = item.change {
                    PriceChangeLabel(change: change)
                } else if let paid = item.entry.details.paid {
                    Text("Paid \((Currency(rawValue: paid.currency) ?? .euro).format(paid.cents) as String)")
                        .foregroundStyle(.secondary)
                }
            }
            .width(min: 90, ideal: 150)
            copyColumns
            cardColumns
        }
        .contextMenu(forSelectionType: Int64.self) { ids in
            if let printing = printing(ids) {
                Button("Card Details") { showDetails(printing) }
            }
        } primaryAction: { ids in // a double-click, or Return
            if let printing = printing(ids) { showDetails(printing) }
        }
    }

    // Apart from the others because a table takes ten columns at most.
    @TableColumnBuilder<CollectionItem, KeyPathComparator<CollectionItem>>
    private var copyColumns: some TableColumnContent<CollectionItem, KeyPathComparator<CollectionItem>> {
        TableColumn("Condition", value: \.conditionRank) {
            Text(model.game.name(ofCondition: $0.entry.details.condition))
        }
        .width(min: 70, ideal: 90)
        TableColumn("Language", value: \.language).width(min: 60, ideal: 80)
        TableColumn("Finish", value: \.finish).width(min: 50, ideal: 70)
        TableColumn("Place", value: \.place).width(min: 60, ideal: 100)
    }

    @TableColumnBuilder<CollectionItem, KeyPathComparator<CollectionItem>>
    private var cardColumns: some TableColumnContent<CollectionItem, KeyPathComparator<CollectionItem>> {
        TableColumn("Rarity", value: \.rarityRank) { Text($0.card?.printing.rarity.capitalized ?? "") }
            .width(min: 60, ideal: 80)
        TableColumn("Added", value: \.addedAt) {
            Text($0.addedAt.dayText)
        }
        .width(min: 80, ideal: 120)
    }

    private func printing(_ ids: Set<Int64>) -> Printing? {
        guard ids.count == 1 else { return nil }
        return model.visible.first { ids.contains($0.id) }?.card?.printing
    }
}

private struct CollectionGrid: View {
    var model: CollectionModel
    var showDetails: (Printing) -> Void

    var body: some View {
        ScrollView {
            LazyVGrid(columns: CardSize.columns(model.session.cardWidth), spacing: CardSize.spacing) {
                ForEach(model.visible) { item in
                    CollectionCell(model: model, item: item, isSelected: model.selection.contains(item.id)) {
                        if let printing = item.card?.printing { showDetails(printing) }
                    }
                }
            }
            .padding(12)
        }
        .keepsPlace(among: { model.visible.map(\.id) }, cardWidth: model.session.cardWidth)
        // Behind the cards, so clicking between them clears the selection.
        .background { Color.clear.contentShape(.rect).onTapGesture { model.selection = [] } }
        .focusable()
        .focusEffectDisabled()
        .onKeyPress(keys: ["a"]) { press in
            guard press.modifiers == .command else { return .ignored }
            model.selectAll()
            return .handled
        }
    }
}

private struct CollectionCell: View {
    var model: CollectionModel
    var item: CollectionItem
    var isSelected: Bool
    var showDetails: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            EntryImage(item: item, isLarge: CardSize.needsLargeImages(model.session.cardWidth))
            Text(item.name).font(.callout).lineLimit(1)
            HStack {
                Text("\(item.entry.card.setCode.uppercased()) \(item.entry.card.collectorNumber)")
                Spacer()
                Text("×\(item.quantity)").fontWeight(.semibold)
            }
            .font(.caption).monospacedDigit()
            // The place comes first, because it's what sets copies apart most.
            Text(((item.place.isEmpty ? [] : [item.place])
                + [model.game.name(ofCondition: item.entry.details.condition), item.language, item.finish])
                .joined(separator: ", "))
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            HStack {
                Text(model.session.currency.format(item.price))
                    .monospacedDigit()
                    .foregroundStyle(item.price == nil ? .secondary : .primary)
                Spacer()
                if let change = item.change { PriceChangeLabel(change: change, isShort: true) }
            }
            .font(.caption)
        }
        .padding(6)
        .background(isSelected ? AnyShapeStyle(.tint.opacity(0.2)) : AnyShapeStyle(.clear),
                    in: .rect(cornerRadius: 8))
        .overlay {
            if isSelected { RoundedRectangle(cornerRadius: 8).strokeBorder(.tint, lineWidth: 2) }
        }
        .contentShape(.rect)
        .contextMenu { Button("Card Details", action: showDetails) }
        // In this order, so clicking the button that turns a card over doesn't open it.
        .onTapGesture(count: 2, perform: showDetails)
        .simultaneousGesture(TapGesture().onEnded {
            let keys = NSEvent.modifierFlags
            model.select(item, keys.contains(.command) ? .toggle : keys.contains(.shift) ? .range : .only)
        })
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { model.select(item, .only) }
        .accessibilityAction(named: "Card details", showDetails)
        .accessibilityAction(named: "Add to selection") { model.select(item, .toggle) }
    }
}

struct EntryImage: View {
    var item: CollectionItem
    var isLarge = false

    var body: some View {
        if let printing = item.card?.printing {
            TurningCardImage(printing: printing, isLarge: isLarge)
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 6).fill(.quaternary)
                Text("Not in the current catalogue").font(.caption).multilineTextAlignment(.center).padding(4)
            }
            .aspectRatio(488 / 680, contentMode: .fit)
        }
    }
}
