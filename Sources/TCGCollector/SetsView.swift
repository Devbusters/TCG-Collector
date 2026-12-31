import CatalogueKit
import SwiftUI

/// Every set with how much of it is collected, or the cards of one set.
struct SetsView: View {
    @Bindable var model: SetsModel
    var showDetails: (Printing) -> Void

    var body: some View {
        Group {
            if let set = model.openSet {
                OpenSet(model: model, set: set, showDetails: showDetails)
            } else {
                list
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: model.source) { await model.refresh() }
        .sheet(item: $model.shoppingList) { ShoppingListView(model: $0) }
    }

    private var list: some View {
        VStack(spacing: 0) {
            HStack {
                ClearableField("Find a set by name or code", text: $model.searchText)
                Picker("Sort by", selection: $model.sort) {
                    ForEach(SetsModel.Sort.allCases) { Text($0.rawValue).tag($0) }
                }
                .fixedSize()
                Toggle("Unique cards only", isOn: $model.countsUniqueCards)
                    .help("Count each different card once, rather than every printing of it")
                Toggle("Hide sets I have no cards from", isOn: $model.hidesEmptySets)
            }
            .padding(.horizontal).padding(.bottom)
            Divider()
            if let problem = model.problem {
                ContentUnavailableView(
                    "Couldn't read the sets", systemImage: "exclamationmark.triangle",
                    description: Text(problem))
            } else if !model.hasLoaded {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.visibleSets.isEmpty {
                ContentUnavailableView {
                    Label("No sets to show", systemImage: "square.stack")
                } description: {
                    Text(model.hidesEmptySets ? "Sets you have no cards from are hidden."
                         : "No set matches what you typed.")
                } actions: {
                    if model.hidesEmptySets {
                        Button("Show Every Set") { model.hidesEmptySets = false }
                    }
                }
            } else {
                List(model.visibleSets) { set in
                    Button { model.open(set.set) } label: {
                        SetRow(set: set.set, count: model.count(set))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

private struct SetRow: View {
    var set: CardSet
    var count: SetsModel.Count

    var body: some View {
        HStack(spacing: 16) {
            SetSymbol(set: set)
            VStack(alignment: .leading) {
                Text(set.name).lineLimit(1)
                Text("\(set.code.uppercased()), \(String(set.releasedAt.prefix(4)))")
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            SetBar(count: count).frame(width: 380)
            Image(systemName: "chevron.right").foregroundStyle(.tertiary).accessibilityHidden(true)
        }
        .padding(.vertical, 5)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

private struct SetBar: View {
    var count: SetsModel.Count

    var body: some View {
        HStack(spacing: 12) {
            ProgressView(value: count.fraction)
                .tint(count.isComplete ? .green : count.owned == 0 ? .clear : .accentColor)
                .accessibilityHidden(true) // the text beside it says the same
            Text("\(count.owned) of \(count.total)")
                .frame(width: 95, alignment: .trailing)
            Text(count.isComplete ? "Complete" : count.percentage)
                .fontWeight(.semibold)
                .frame(width: 75, alignment: .trailing)
        }
        .monospacedDigit()
    }
}

private struct OpenSet: View {
    @Bindable var model: SetsModel
    var set: CardSet
    var showDetails: (Printing) -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                Button { model.close() } label: { Label("All Sets", systemImage: "chevron.left") }
                    .keyboardShortcut("[")
                SetSymbol(set: set, size: 22)
                Text(set.name).font(.headline).lineLimit(1)
                Spacer()
                if let count = model.openCount { SetBar(count: count).frame(width: 340) }
            }
            .padding(.horizontal)
            HStack {
                Picker("Show", selection: $model.show) {
                    ForEach(SetsModel.Show.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Toggle("Unique cards only", isOn: $model.countsUniqueCards)
                    .help("Show each different card once, rather than every printing of it")
                Spacer()
                CardSizeSlider(session: model.session)
                Button("List Missing Cards…") { model.openShoppingList() }
                    .disabled(model.missing.isEmpty)
                    .help("Prices for the missing cards, and a list to paste into a shop")
            }
            .padding()
            Divider()
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder private var content: some View {
        let cards = model.cards
        if let problem = model.problem {
            ContentUnavailableView(
                "Couldn't read this set", systemImage: "exclamationmark.triangle",
                description: Text(problem))
        } else if model.isLoadingSet {
            ProgressView()
        } else if cards.isEmpty {
            ContentUnavailableView(
                model.show == .missing ? "Nothing missing" : "You have no cards from this set",
                systemImage: model.show == .missing ? "checkmark.circle" : "rectangle.stack")
        } else {
            ScrollView {
                LazyVGrid(columns: CardSize.columns(model.session.cardWidth), spacing: CardSize.spacing) {
                    ForEach(cards) { printing in
                        SetCell(printing: printing, owned: model.owned(printing),
                                isFaded: model.show == .all && model.owned(printing) == 0,
                                isLarge: CardSize.needsLargeImages(model.session.cardWidth),
                                isSelected: model.selection == printing.id,
                                select: { model.selection = printing.id },
                                showDetails: { showDetails(printing) })
                    }
                }
                .padding(12)
            }
            .keepsPlace(among: { cards.map(\.id) }, cardWidth: model.session.cardWidth)
        }
    }
}

private struct SetCell: View {
    var printing: Printing
    var owned: Int
    /// Sets missing cards apart when they're shown among the owned ones.
    var isFaded: Bool
    var isLarge: Bool
    var isSelected: Bool
    var select: () -> Void
    var showDetails: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            // Faded, not turned grey, because Scryfall doesn't allow desaturating card images.
            TurningCardImage(printing: printing, isLarge: isLarge).opacity(isFaded && !isSelected ? 0.35 : 1)
            Text(printing.name).font(.callout).lineLimit(1)
            HStack {
                Text(printing.collectorNumber).monospacedDigit()
                Spacer()
                Text(owned > 0 ? "\(owned) owned" : "Missing")
                    .fontWeight(owned > 0 ? .semibold : .regular)
                    .foregroundStyle(owned > 0 ? .primary : .secondary)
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
        .simultaneousGesture(TapGesture().onEnded(select))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, select)
        .accessibilityAction(named: "Card details", showDetails)
    }
}
