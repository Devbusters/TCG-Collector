import CatalogueKit
import CollectionKit
import SwiftUI

struct AddCardsView: View {
    @Bindable var model: AddCardsModel
    var showDetails: (Printing) -> Void

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        SearchField(text: $model.text, prompt: prompt, onKey: handle)
                            .overlay(alignment: .trailing) {
                                if !model.text.isEmpty {
                                    ClearButton { model.text = "" }.imageScale(.large).padding(.trailing, 8)
                                }
                            }
                        SearchHelpButton()
                    }
                    DefaultsBar(model: model)
                    status
                }
                .padding()
                Divider()
                ResultsGrid(model: model, showDetails: showDetails)
                Divider()
                HStack {
                    Text("\(count). Card data from Scryfall, \(model.catalogue.info.sourceDate.dayText).")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Spacer()
                    CardSizeSlider(session: model.session)
                }
                .padding(8)
            }
            .frame(minWidth: 480, maxWidth: .infinity, maxHeight: .infinity)
            RecentList(model: model)
                .frame(minWidth: 260, idealWidth: 300, maxWidth: 420, maxHeight: .infinity)
        }
    }

    /// How many cards the search found, or how many there are.
    private var count: String {
        guard let total = model.total else { return "\(model.catalogue.info.printingCount) printings" }
        let found = "\(total.formatted()) \(total == 1 ? "result" : "results")"
        return total > model.results.count
            ? "Showing the first \(model.results.count.formatted()) of \(found)" : found
    }

    private var prompt: String {
        if let set = model.lockedSet { "Number or name in \(set.name)" }
        else { "Card name, set and number (lea 161), or filters (t:elf c:g)" }
    }

    @ViewBuilder private var status: some View {
        let message = model.showsCurrentResults && !model.problems.isEmpty
            ? .init(text: model.problems.joined(separator: " "), isProblem: true) : model.message
        Label(message?.text ?? "Type a name or number, or pick a card with the arrow keys, then press Return to add it.",
              systemImage: message.map { $0.isProblem ? "exclamationmark.triangle.fill" : "checkmark.circle.fill" } ?? "return")
            .foregroundStyle(message == nil ? AnyShapeStyle(.secondary)
                             : message!.isProblem ? AnyShapeStyle(.orange) : AnyShapeStyle(.primary))
            .lineLimit(2, reservesSpace: true)
    }

    private func handle(_ key: SearchField.Key) -> Bool {
        switch key {
        case .submit: model.submit()
        case .cancel: model.text = ""
        case _ where model.results.isEmpty: return false
        case .up: model.moveSelection(by: -model.columns)
        case .down: model.moveSelection(by: model.columns)
        case .left: model.moveSelection(by: -1)
        case .right: model.moveSelection(by: 1)
        }
        return true
    }
}

/// The set lock and the details every new card gets.
private struct DefaultsBar: View {
    @Bindable var model: AddCardsModel
    @State private var isChoosingSet = false

    var body: some View {
        HStack {
            Button {
                isChoosingSet = true
            } label: {
                Label(model.lockedSet.map { "\($0.name) (\($0.code.uppercased()))" } ?? "Any set",
                      systemImage: model.lockedSet == nil ? "lock.open" : "lock.fill")
                    .lineLimit(1)
            }
            .help("Lock a set, so a number alone finds the card (⌘L)")
            .popover(isPresented: $isChoosingSet) {
                SetPicker(model: model, isPresented: $isChoosingSet)
            }
            DetailPickers(game: model.game, finishes: model.game.finishes.map(\.id),
                          details: $model.defaults)
            PlacePicker(places: model.session.places, selection: model.defaults.place) {
                model.defaults.place = $0
            }
            .labelsHidden()
            .help("The binder or box new cards go in")
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct DetailPickers: View {
    var game: Game
    var finishes: [String]
    @Binding var details: CopyDetails

    var body: some View {
        Group {
            Picker("Condition", selection: $details.condition) { options(game.conditions) }
            Picker("Language", selection: $details.language) {
                options(game.languages)
                if !game.languages.contains(where: { $0.id == details.language }) {
                    Text(details.language).tag(details.language)
                }
            }
            Picker("Finish", selection: $details.finish) {
                options(game.finishes.filter { finishes.contains($0.id) })
            }
        }
        .labelsHidden()
    }

    private func options(_ options: [Game.Option]) -> some View {
        ForEach(options) { Text($0.name).tag($0.id) }
    }
}

private struct SetPicker: View {
    var model: AddCardsModel
    @Binding var isPresented: Bool
    @State private var filter = ""

    private var sets: [CardSet] {
        filter.isEmpty ? model.sets : model.sets.filter {
            $0.name.localizedCaseInsensitiveContains(filter)
                || $0.code.localizedCaseInsensitiveContains(filter)
        }
    }

    var body: some View {
        VStack {
            ClearableField("Set name or code", text: $filter, startsFocused: true)
                .onSubmit { if let first = sets.first { choose(first) } }
            List {
                if filter.isEmpty {
                    Button("Any set") { choose(nil) }
                }
                ForEach(sets) { set in
                    Button { choose(set) } label: {
                        HStack {
                            Text(set.name)
                            Spacer()
                            Text(set.code.uppercased()).monospaced().foregroundStyle(.secondary)
                        }
                        .contentShape(.rect)
                    }
                }
            }
            .buttonStyle(.plain)
        }
        .padding()
        .frame(width: 360, height: 400)
    }

    private func choose(_ set: CardSet?) {
        model.lockedSet = set
        isPresented = false
    }
}

private struct ResultsGrid: View {
    var model: AddCardsModel
    var showDetails: (Printing) -> Void

    var body: some View {
        Group {
            if model.foundNothing {
                ContentUnavailableView.search(text: model.text)
            } else {
                grid
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var grid: some View {
        GeometryReader { geometry in
            let columns = CardSize.count(model.session.cardWidth, in: geometry.size.width)
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVGrid(
                        columns: CardSize.columns(model.session.cardWidth, count: columns),
                        spacing: CardSize.spacing
                    ) {
                        ForEach(Array(model.results.enumerated()), id: \.element.id) { index, printing in
                            ResultCell(model: model, printing: printing, isSelected: index == model.selection)
                                .contextMenu {
                                    Button("Add to Collection") { model.add(printing) }
                                    Button("Card Details") { showDetails(printing) }
                                }
                        }
                    }
                    .padding(CardSize.spacing)
                }
                .keepsPlace(among: { model.results.map(\.id) }, cardWidth: model.session.cardWidth)
                .onChange(of: model.selection) {
                    if let selection = model.selection, model.results.indices.contains(selection) {
                        scroll.scrollTo(model.results[selection].id)
                    }
                }
                .onChange(of: model.resultsVersion) {
                    if let first = model.results.first { scroll.scrollTo(first.id, anchor: .top) }
                }
            }
            .onChange(of: columns, initial: true) { model.columns = columns }
        }
    }
}

private struct ResultCell: View {
    var model: AddCardsModel
    var printing: Printing
    var isSelected: Bool

    var body: some View {
        let owned = model.owned[printing.id] ?? 0
        VStack(alignment: .leading, spacing: 4) {
            CardImage(printing: printing, isLarge: CardSize.needsLargeImages(model.session.cardWidth))
            Text(printing.name).font(.callout).lineLimit(1)
            Text("\(model.label(printing)), \(String(printing.releasedAt.prefix(4)))")
                .font(.caption).monospacedDigit()
            Text(printing.setName).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            HStack(spacing: 3) {
                if owned > 0 { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                Text(owned > 0 ? "\(owned) owned" : "Not owned")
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
        .onTapGesture(count: 2) { model.add(printing) }
        .simultaneousGesture(TapGesture().onEnded { model.select(printing) })
        .help("Double-click to add")
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { model.add(printing) }
    }
}

private struct RecentList: View {
    var model: AddCardsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(model.recent.isEmpty ? "Just added" : "Just added: \(model.recent.count)")
                .font(.headline)
                .padding()
            Divider()
            if model.recent.isEmpty {
                ContentUnavailableView(
                    "Nothing added yet", systemImage: "tray",
                    description: Text("Cards you add appear here until you quit, so you can fix or undo them."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { scroll in
                    List(model.recent) { RecentRow(model: model, addition: $0) }
                        // The list otherwise stays where it is when rows appear above.
                        .onChange(of: model.recent.first?.id) { _, newest in
                            if let newest { scroll.scrollTo(newest, anchor: .top) }
                        }
                }
            }
        }
    }
}

private struct RecentRow: View {
    @Bindable var model: AddCardsModel
    var addition: Addition

    private var places: [String] {
        let chosen = model.defaults.place
        return model.session.places + (chosen.isEmpty || model.session.places.contains(chosen) ? [] : [chosen])
    }

    var body: some View {
        HStack(alignment: .top) {
            CardImage(printing: addition.printing).frame(width: 44)
            VStack(alignment: .leading, spacing: 3) {
                Text(addition.printing.name).lineLimit(1)
                Text(model.label(addition.printing)).font(.caption).monospacedDigit()
                Text(model.describe(addition.details)).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                model.pricing = addition.id
            } label: {
                Label("Set the price paid for \(addition.printing.name)", systemImage: "tag")
                    .labelStyle(.iconOnly)
            }
            .buttonStyle(.borderless)
            .help("Set the price paid (⌥⌘P for the last card)")
            .popover(isPresented: Binding { model.pricing == addition.id } set: {
                if !$0, model.pricing == addition.id { model.pricing = nil }
            }) {
                PaidPopover(model: model, addition: addition)
            }
            Menu {
                DetailPickers(game: model.game, finishes: addition.printing.finishes,
                              details: Binding { addition.details } set: { model.change(addition, to: $0) })
                    .pickerStyle(.menu)
                Picker("Place", selection: Binding { addition.details.place } set: { place in
                    var details = addition.details
                    details.place = place
                    model.change(addition, to: details)
                }) {
                    Text("No place").tag("")
                    ForEach(places, id: \.self) { Text($0).tag($0) }
                }
                .pickerStyle(.menu)
                Divider()
                Button("Remove This Card", role: .destructive) { model.undo(addition) }
            } label: {
                Label("Correct \(addition.printing.name)", systemImage: "ellipsis.circle")
                    .labelStyle(.iconOnly)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .padding(.vertical, 2)
    }
}

/// Asks what a card cost. Return saves it and goes back to typing cards.
private struct PaidPopover: View {
    var model: AddCardsModel
    var addition: Addition
    @State private var text = ""
    @State private var isUnclear = false

    var body: some View {
        VStack(alignment: .leading) {
            Text("Price paid for \(addition.printing.name)")
            HStack {
                ClearableField("Not set", text: $text, startsFocused: true).onSubmit(save)
                Text(model.session.currency.symbol)
                Button("Save", action: save)
            }
            if isUnclear { Text("Type an amount, like 2.50").font(.caption).foregroundStyle(.orange) }
        }
        .padding()
        .frame(width: 260)
        .onAppear {
            if let paid = addition.details.paid, paid.currency == model.session.currency.rawValue {
                text = Currency.typed(paid.cents)
            }
        }
    }

    private func save() {
        if model.setPaid(text, for: addition) { model.pricing = nil } else { isUnclear = true }
    }
}
