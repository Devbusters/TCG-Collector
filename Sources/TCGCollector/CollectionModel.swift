import CatalogueKit
import CollectionKit
import Foundation
import Observation

@MainActor @Observable
final class CollectionModel {
    struct Totals: Equatable {
        var cards = 0
        var printings = 0
        /// In cents. Leaves out cards without a price, which are counted in `unpriced`.
        var value = 0
        var unpriced = 0
        /// How the cards bought in the chosen currency compare with what they cost. Nil if
        /// there are none with both prices.
        var change: PriceChange?
        /// How many cards `change` counts.
        var compared = 0

        init(_ items: [CollectionItem], currency: Currency) {
            cards = items.reduce(0) { $0 + $1.quantity }
            printings = Set(items.map(\.entry.card.sourceID)).count
            value = items.reduce(0) { $0 + ($1.price ?? 0) * $1.quantity }
            unpriced = items.reduce(0) { $0 + ($1.price == nil ? $1.quantity : 0) }
            for item in items {
                guard let one = item.change, one.currency == currency else { continue }
                change = PriceChange(
                    paid: (change?.paid ?? 0) + one.paid * item.quantity,
                    now: (change?.now ?? 0) + one.now * item.quantity, currency: currency)
                compared += item.quantity
            }
        }
    }

    private(set) var catalogue: Catalogue
    let session: CollectionSession
    var game: Game { session.game }

    // MARK: What to show

    var searchText = "" { didSet { if searchText != oldValue { arrange() } } }
    var filters = CollectionFilters() { didSet { if filters != oldValue { arrange() } } }
    var sortOrder = [KeyPathComparator(\CollectionItem.addedAt, order: .reverse)] {
        didSet {
            guard sortOrder != oldValue else { return }
            sort()
            arrange()
        }
    }
    enum Layout { case images, table, sets }
    var layout = Layout.images {
        // The sets have no side panel, so nothing there should stay selected out of sight.
        didSet { if layout == .sets { selection = [] } }
    }

    private(set) var items: [CollectionItem] = []
    /// The items that match the search and filters, in order.
    private(set) var visible: [CollectionItem] = []
    private(set) var totals = Totals([], currency: .euro)
    private(set) var visibleTotals = Totals([], currency: .euro)
    /// Sets with cards in the collection, by name.
    private(set) var ownedSets: [(code: String, name: String)] = []
    private(set) var hasLoaded = false
    /// Parts of the search that weren't understood.
    private(set) var searchProblems: [String] = []
    private(set) var isPreparingSearch = false
    /// Tells the other screens about a new name for a place.
    var onRename: (_ old: String, _ new: String) -> Void = { _, _ in }

    // MARK: Editing

    var selection: Set<Int64> = [] {
        didSet { if selection != oldValue { commitDrafts() } }
    }
    private(set) var message: AddCardsModel.Message?

    private var edits: [(name: String, edit: CollectionEdit)] = []
    private var notesDraft: (id: Int64, text: String)?
    private var paidDraft: (ids: Set<Int64>, copies: Int?, currency: Currency, text: String)?
    /// All the items, in the chosen order.
    private var sorted: [CollectionItem] = []
    /// For searching with filters. Nil until one is first used.
    private var index: SearchIndex?
    private var preparing: Task<Void, Never>?
    private var knownCards: [String: CataloguedCard] = [:]
    private var loadedRevision: Int?
    private var loadedCurrency: Currency?
    /// Where a range selection starts.
    private var anchor: Int64?

    init(catalogue: Catalogue, session: CollectionSession) {
        self.catalogue = catalogue
        self.session = session
    }

    // MARK: - Loading

    /// Reads the collection again if it or the currency changed since the last time.
    func refresh() async {
        guard loadedRevision != session.revision || loadedCurrency != session.currency else { return }
        do {
            // Look new cards up first. After that, nothing here waits, so what's shown always
            // matches what's saved.
            let missing = Set(try session.entries().map(\.card.sourceID))
                .filter { knownCards[$0] == nil }
            if !missing.isEmpty {
                let found = try await catalogue.cards(withIDs: Array(missing))
                knownCards.merge(found) { _, new in new }
            }
            try load()
        } catch {
            message = .init(text: error.localizedDescription, isProblem: true)
        }
        hasLoaded = true
    }

    /// Switches to a newer catalogue. Its cards are looked up first, so the screen never shows
    /// them as missing.
    func use(_ new: Catalogue) async throws {
        let ids = Set(try session.entries().map(\.card.sourceID))
        let found = try await new.cards(withIDs: Array(ids))
        catalogue = new
        index = nil
        knownCards = found
        loadedRevision = nil
        if hasLoaded { await refresh() }
    }

    private func load() throws {
        // A newer catalogue or another currency changes every item.
        let canReuseItems = loadedRevision != nil && loadedCurrency == session.currency
        loadedRevision = session.revision
        loadedCurrency = session.currency
        // Preparing an item takes a while with thousands of them, so unchanged ones are kept.
        let old = canReuseItems ? Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) }) : [:]
        items = try session.entries().map { entry in
            let card = knownCards[entry.card.sourceID]
            if let item = old[entry.id], item.entry == entry, (item.card == nil) == (card == nil) {
                return item
            }
            return CollectionItem(entry: entry, card: card, game: game, currency: session.currency)
        }
        totals = Totals(items, currency: session.currency)
        ownedSets = Dictionary(items.map { ($0.entry.card.setCode, $0.entry.card.setName) }) { first, _ in first }
            .map { (code: $0.key, name: $0.value) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        if let code = filters.setCode, !ownedSets.contains(where: { $0.code == code }) {
            filters.setCode = nil
        }
        if let place = filters.place, !place.isEmpty, !session.places.contains(place) {
            filters.place = nil
        }
        sort()
        arrange()
    }

    /// Starts from the order the items were in, because sorting a list that's almost in order is
    /// much faster.
    private func sort() {
        var current = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        let known = sorted.compactMap { current.removeValue(forKey: $0.id) }
        let new = items.filter { current[$0.id] != nil }
        // Ties are broken by set and number, so the order never looks random.
        sorted = (known + new).sorted(using: sortOrder + [
            KeyPathComparator(\.setAndNumber, comparator: String.StandardComparator.lexical),
            KeyPathComparator(\.id),
        ])
    }

    private func arrange() {
        let query = SearchQuery(searchText)
        searchProblems = []
        isPreparingSearch = false
        if query.isPlain {
            let words = CollectionItem.searchWords(searchText)
            visible = sorted.filter { filters.matches($0) && $0.matches(words) }
        } else if let index {
            let filter = SearchFilter(query, index: index, inCollection: true)
            searchProblems = filter.problems
            visible = sorted.filter {
                filters.matches($0) && (filter.isEmpty
                    || filter.matches(printing: $0.entry.card.sourceID, copy: $0.searchCopy))
            }
        } else {
            // The first search with filters waits a moment for the card data to be read.
            isPreparingSearch = true
            visible = sorted.filter(filters.matches)
            prepareIndex()
        }
        visibleTotals = Totals(visible, currency: session.currency)
        // Editing something that can't be seen would be a nasty surprise.
        let shown = Set(visible.map(\.id))
        if !selection.isSubset(of: shown) { selection.formIntersection(shown) }
    }

    private func prepareIndex() {
        guard preparing == nil else { return }
        let catalogue = catalogue
        preparing = Task {
            do {
                let new = try await catalogue.searchIndex()
                preparing = nil
                // A newer catalogue may have come in the meantime. It gets its own.
                if catalogue.info == self.catalogue.info { index = new }
                arrange()
            } catch {
                preparing = nil
                message = .init(text: error.localizedDescription, isProblem: true)
            }
        }
    }

    /// Waits for a search with filters to be ready.
    func finishPreparing() async { while let preparing { await preparing.value } }

    var isFiltered: Bool {
        filters != CollectionFilters() || !searchText.trimmingCharacters(in: .whitespaces).isEmpty
    }

    func showAll() {
        filters = CollectionFilters()
        searchText = ""
    }

    // MARK: - Selecting

    var selected: [CollectionItem] { visible.filter { selection.contains($0.id) } }

    enum Click { case only, toggle, range }

    func select(_ item: CollectionItem, _ click: Click) {
        switch click {
        case .only:
            selection = [item.id]
            anchor = item.id
        case .toggle:
            selection.formSymmetricDifference([item.id])
            anchor = item.id
        case .range:
            guard let start = visible.firstIndex(where: { $0.id == anchor }),
                  let end = visible.firstIndex(where: { $0.id == item.id })
            else { return select(item, .only) }
            selection = Set(visible[min(start, end)...max(start, end)].map(\.id))
        }
    }

    func selectAll() { selection = Set(visible.map(\.id)) }

    // MARK: - Editing

    func setCondition(_ condition: String, copies: Int? = nil) {
        edit("Condition Change", copies: copies) { entry, _ in entry.details.condition = condition }
    }

    func setLanguage(_ language: String, copies: Int? = nil) {
        edit("Language Change", copies: copies) { entry, _ in entry.details.language = language }
    }

    func setPlace(_ place: String, copies: Int? = nil) {
        edit("Place Change", copies: copies) { entry, _ in entry.details.place = place }
    }

    /// Moves every card in a place to one with another name. If there is one already, they join.
    func renamePlace(_ old: String, to new: String) {
        commitDrafts()
        guard new != old else { return }
        let wasFiltered = filters.place == old
        apply("Place Rename", to: items.filter { $0.entry.details.place == old }) { entry, _ in
            entry.details.place = new
        }
        guard message?.isProblem != true else { return }
        if wasFiltered { filters.place = new }
        onRename(old, new)
    }

    /// Leaves out cards that don't come in this finish, and says how many.
    func setFinish(_ finish: String, copies: Int? = nil) {
        let unavailable = selected.filter { !comes($0, in: finish) }
        edit("Finish Change", copies: copies) { entry, item in
            if self.comes(item, in: finish) { entry.details.finish = finish }
        }
        if !unavailable.isEmpty, message?.isProblem != true {
            let name = game.name(ofFinish: finish).lowercased()
            message = .init(text: unavailable.count == 1
                ? "\(unavailable[0].name) has no \(name) version, so it wasn't changed."
                : "\(unavailable.count) entries have no \(name) version, so they weren't changed.",
                isProblem: true)
        }
    }

    func setQuantity(_ quantity: Int) {
        guard quantity > 0 else { return }
        edit("Quantity Change") { entry, _ in entry.quantity = quantity }
    }

    func removeSelected() {
        edit("Removal") { entry, _ in entry.quantity = 0 }
    }

    private func comes(_ item: CollectionItem, in finish: String) -> Bool {
        // Without catalogue data, trust the person holding the card.
        item.card?.printing.finishes.contains(finish) ?? true
    }

    private func edit(
        _ name: String, copies: Int? = nil,
        _ change: (inout CollectionEntry, CollectionItem) -> Void
    ) {
        commitDrafts()
        let targets = selected
        guard !targets.isEmpty else { return }
        apply(name, to: targets, copies: copies, change)
    }

    private func apply(
        _ name: String, to targets: [CollectionItem], copies: Int? = nil,
        _ change: (inout CollectionEntry, CollectionItem) -> Void
    ) {
        let byID = Dictionary(uniqueKeysWithValues: targets.map { ($0.id, $0) })
        let printings = Set(targets.map(\.entry.card.sourceID))
        do {
            message = nil
            let edit = try session.save { store in
                try store.edit(targets.map(\.id), copies: copies) { entry in
                    // Copies that joined an entry earlier in this edit are already done.
                    if let item = byID[entry.id] { change(&entry, item) }
                }
            }
            guard !edit.isEmpty else { return }
            edits.append((name, edit))
            let old = selection
            try load()
            // If the selected entries joined others, select those instead.
            if selection.count < old.count {
                selection.formUnion(visible.filter {
                    edit.touches($0.id) && printings.contains($0.entry.card.sourceID)
                }.map(\.id))
            }
        } catch {
            message = .init(text: "Not saved: \(error.localizedDescription)", isProblem: true)
        }
    }

    /// Adds imported cards, as one change that can be undone.
    func add(_ copies: [NewCopies], replacing: Bool) async throws {
        commitDrafts()
        let edit = try await session.add(copies, replacing: replacing)
        edits.append(("Import", edit))
        selection = []
        showAll()
        if layout == .sets { layout = .images }
        await refresh()
        let count = copies.reduce(0) { $0 + $1.quantity }
        message = .init(text: "Imported \(count.formatted()) \(count == 1 ? "card" : "cards"). ⌘Z takes them out again.")
    }

    // MARK: - Price paid

    /// The currency a price typed for the selected cards is in: the one they were bought in, or
    /// the one prices are shown in.
    var paidCurrency: Currency {
        let used = Set(selected.map(\.entry.details.paid?.currency))
        return used.count == 1 ? used.first!.flatMap(Currency.init) ?? session.currency
            : session.currency
    }

    /// What was paid for each selected card, as typed. Empty if they differ.
    var paidText: String {
        if let paidDraft, paidDraft.ids == selection { return paidDraft.text }
        let paid = Set(selected.map(\.entry.details.paid?.cents))
        return paid.count == 1 && hasOnePaidCurrency ? paid.first!.map(Currency.typed) ?? "" : ""
    }

    /// Whether the selected cards cost different amounts.
    var paidIsMixed: Bool {
        Set(selected.map(\.entry.details.paid?.cents)).count > 1 || !hasOnePaidCurrency
    }

    private var hasOnePaidCurrency: Bool {
        Set(selected.map(\.entry.details.paid?.currency)).count == 1
    }

    func draftPaid(_ text: String, copies: Int? = nil) {
        // The field also reports its text when nothing was typed.
        guard text != paidText else { return }
        paidDraft = (selection, copies, paidDraft?.currency ?? paidCurrency, text)
    }

    private func commitPaid() {
        guard let draft = paidDraft else { return }
        paidDraft = nil
        let targets = items.filter { draft.ids.contains($0.id) }
        let isEmpty = draft.text.trimmingCharacters(in: .whitespaces).isEmpty
        let cents = Currency.cents(from: draft.text)
        guard isEmpty || cents != nil else {
            message = .init(text: "“\(draft.text)” isn't an amount, so the price paid wasn't changed.", isProblem: true)
            return
        }
        let paid = cents.map { Paid(cents: $0, currency: draft.currency.rawValue) }
        apply("Price Change", to: targets, copies: draft.copies) { entry, _ in entry.details.paid = paid }
    }

    // MARK: - Notes

    /// Saves what's being typed, once the typing is done rather than at each key.
    func commitDrafts() {
        commitNotes()
        commitPaid()
    }

    func notes(for item: CollectionItem) -> String {
        notesDraft?.id == item.id ? notesDraft!.text : item.entry.notes
    }

    func draftNotes(_ text: String, for item: CollectionItem) {
        if notesDraft?.id != item.id { commitDrafts() }
        notesDraft = (item.id, text)
    }

    private func commitNotes() {
        guard let draft = notesDraft else { return }
        notesDraft = nil
        guard let item = items.first(where: { $0.id == draft.id }),
              item.entry.notes != draft.text else { return }
        apply("Notes Change", to: [item]) { entry, _ in entry.notes = draft.text }
    }

    // MARK: - Undo

    var undoName: String? { edits.last?.name }

    func undo() {
        commitDrafts()
        guard let last = edits.popLast() else { return }
        do {
            try session.save { try $0.undo(last.edit) }
            try load()
            message = .init(text: "Undid the \(last.name.lowercased()).")
        } catch {
            message = .init(text: error.localizedDescription, isProblem: true)
        }
    }
}
