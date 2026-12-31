import CatalogueKit
import CollectionKit
import Foundation
import Observation

/// The decks, and how much of the open one is in the collection.
@MainActor @Observable
final class DecksModel {
    struct Row: Identifiable, Equatable {
        var card: Deck.Card
        /// Nil until the catalogue has been read, or if it doesn't have the card.
        var facts: DeckFacts?
        /// How many of these copies are owned, in any printing.
        var have: Int
        /// The binders and boxes they're in.
        var places: [String]
        /// The printing asked for, or one that's owned, or the newest.
        var shown: CataloguedCard?
        /// The printing to buy, and its price.
        var cheapest: CataloguedCard?
        var price: FinishPrice?
        /// Why the format doesn't allow it.
        var problem: String?

        var id: String { card.id }
        /// Cards on the maybeboard aren't needed.
        var missing: Int { card.board == .maybe ? 0 : max(0, card.quantity - have) }
    }

    struct Section: Identifiable, Equatable {
        var title: String
        var rows: [Row]
        var id: String { title }
        var count: Int { rows.reduce(0) { $0 + $1.card.quantity } }
    }

    /// What the rows were worked out from.
    struct Source: Equatable {
        var revision: Int
        var catalogueDate: Date
        var cards: Set<String>
        var currency: Currency
    }

    let session: CollectionSession
    private(set) var decks: [Deck] = []
    private(set) var sections: [Section] = []
    private(set) var message: AddCardsModel.Message?
    var openID: Int64? {
        didSet {
            guard openID != oldValue else { return }
            selection = nil
            message = nil
            addText = ""
            arrange()
        }
    }
    /// The row that's picked.
    var selection: String?
    /// Whether copies already in other decks don't count as owned.
    var leavesOutUsed: Bool {
        didSet {
            settings.set(leavesOutUsed, forKey: "leavesOutUsed")
            arrange()
        }
    }

    // MARK: Adding cards

    var addText = "" { didSet { if addText != oldValue { search() } } }
    var addsOnlyOwned: Bool {
        didSet {
            settings.set(addsOnlyOwned, forKey: "addsOnlyOwned")
            search()
        }
    }
    var addBoard = Deck.Board.main
    /// One printing for each card found.
    private(set) var found: [Printing] = []
    private var searching: Task<Void, Never>?

    // MARK: Sheets

    var shoppingList: ShoppingListModel?
    var creating: NewDeckModel?

    private var catalogue: Catalogue
    private let settings: UserDefaults
    private var facts: [String: DeckFacts] = [:]
    /// Copies of each printing in each place, by the printing's ID.
    private var places: [String: [String: Int]] = [:]
    private var edits: [(name: String, before: Deck?, after: Deck?)] = []

    init(catalogue: Catalogue, session: CollectionSession, settings: UserDefaults) {
        self.catalogue = catalogue
        self.session = session
        self.settings = settings
        leavesOutUsed = settings.bool(forKey: "leavesOutUsed")
        addsOnlyOwned = settings.bool(forKey: "addsOnlyOwned")
        do {
            decks = try session.decks()
            openID = decks.first?.id
        } catch {
            message = .init(text: error.localizedDescription, isProblem: true)
        }
    }

    func use(_ new: Catalogue) {
        catalogue = new
        facts = [:]
    }

    var open: Deck? { decks.first { $0.id == openID } }

    var source: Source {
        Source(revision: session.revision, catalogueDate: catalogue.info.sourceDate,
               cards: Set(open?.cards.map(\.cardID) ?? []), currency: session.currency)
    }

    /// Reads what the open deck needs. Run it whenever `source` changes.
    func refresh() async {
        let source = source
        do {
            let new = source.cards.filter { facts[$0] == nil }
            if !new.isEmpty {
                let found = try await catalogue.deckFacts(ofCards: Array(new))
                guard source.catalogueDate == catalogue.info.sourceDate else { return }
                facts.merge(found) { _, new in new }
            }
            var places: [String: [String: Int]] = [:]
            for entry in try session.entries() where !entry.details.place.isEmpty {
                places[entry.card.sourceID, default: [:]][entry.details.place, default: 0] += entry.quantity
            }
            self.places = places
        } catch {
            guard !Task.isCancelled else { return }
            message = .init(text: error.localizedDescription, isProblem: true)
        }
        arrange()
    }

    // MARK: - Pictures

    struct PictureSource: Equatable {
        var decks: [Deck]
        var catalogueDate: Date
    }

    /// The card that pictures each deck, by the deck's ID.
    private(set) var pictures: [Int64: Printing] = [:]

    var pictureSource: PictureSource {
        PictureSource(decks: decks, catalogueDate: catalogue.info.sourceDate)
    }

    /// Chooses the pictures. Run it whenever `pictureSource` changes. Without one, a deck still works.
    func refreshPictures() async {
        let source = pictureSource
        let ids = Set(source.decks.flatMap { $0.cards.map(\.cardID) })
        let asked = Set(source.decks.flatMap { $0.cards.compactMap(\.printingID) })
        guard let art = try? await catalogue.deckArt(ofCards: ids),
              let printings = try? await catalogue.printings(withIDs: Array(asked)),
              source == pictureSource else { return }
        let byID = Dictionary(printings.map { ($0.id, $0) }) { first, _ in first }
        pictures = Dictionary(uniqueKeysWithValues: source.decks.compactMap { deck in
            Self.pictureCard(of: deck, art: art).flatMap { card in
                (card.printingID.flatMap { byID[$0] } ?? art[card.cardID]?.printing).map { (deck.id, $0) }
            }
        })
    }

    /// The chosen card, or else the commander, or else the card in the main deck that stands out most.
    private static func pictureCard(of deck: Deck, art: [String: DeckArt]) -> Deck.Card? {
        let cards = deck.cards.filter { art[$0.cardID] != nil }
        if let chosen = cards.first(where: { $0.cardID == deck.pictureCardID }) { return chosen }
        if let commander = cards.first(where: { $0.board == .commander }) { return commander }
        let main = cards.filter { $0.board == .main }
        return (main.isEmpty ? cards : main).max {
            let (a, b) = (art[$0.cardID]!.rank, art[$1.cardID]!.rank)
            return a == b ? $0.name > $1.name : a < b
        }
    }

    /// - Parameter row: nil to have the app choose.
    func setPicture(_ row: Row?) { edit("Picture Change") { $0.pictureCardID = row?.card.cardID } }

    // MARK: - Working out what's owned

    private func arrange() {
        guard let open else { return sections = [] }
        let used = leavesOutUsed ? Self.needed(decks.filter { $0.id != open.id }.flatMap(\.cards)) : [:]
        let needed = Self.needed(open.cards)
        var left: [String: Int] = [:]
        for id in Set(open.cards.map(\.cardID)) {
            let owned = facts[id]?.printings.reduce(0) { $0 + (session.owned[$1.id] ?? 0) } ?? 0
            left[id] = max(0, owned - (used[id] ?? 0))
        }
        var rows: [Row] = []
        // The main deck gets the owned copies before the sideboard does.
        for board in Deck.Board.allCases {
            for card in open.cards where card.board == board {
                let have = min(card.quantity, left[card.cardID]!)
                if board != .maybe { left[card.cardID]! -= have }
                rows.append(row(card, have: have, total: needed[card.cardID] ?? 0, format: open.format))
            }
        }
        sections = Self.sections(rows)
        if let selection, !rows.contains(where: { $0.id == selection }) { self.selection = nil }
    }

    /// Copies of each card a deck needs, by the card's ID.
    private static func needed(_ cards: [Deck.Card]) -> [String: Int] {
        cards.reduce(into: [:]) { if $1.board != .maybe { $0[$1.cardID, default: 0] += $1.quantity } }
    }

    private func row(_ card: Deck.Card, have: Int, total: Int, format: String) -> Row {
        guard let facts = facts[card.cardID] else {
            return Row(card: card, have: have, places: [])
        }
        let printings = facts.printings
        let asked = printings.first { $0.id == card.printingID }
        let owned = printings.filter { session.owned[$0.id] ?? 0 > 0 }
        let priced = (asked.map { [$0] } ?? printings).compactMap { printing in
            printing.firstPrice(game: session.game, currency: session.currency).map { (printing, $0) }
        }
        let cheapest = priced.min { $0.1.cents < $1.1.cents }
        let today = Date.now.formatted(.iso8601.year().month().day())
        let isReal = !format.isEmpty && card.board != .maybe
        return Row(
            card: card, facts: facts, have: have,
            places: Set(owned.flatMap { places[$0.id]?.keys.map { $0 } ?? [] })
                .sorted { $0.localizedStandardCompare($1) == .orderedAscending },
            shown: asked ?? owned.first ?? printings.first { $0.printing.releasedAt <= today } ?? printings.first,
            cheapest: cheapest?.0 ?? asked ?? printings.first, price: cheapest?.1,
            problem: isReal ? facts.problem(
                copies: total, format: format, formatName: session.game.name(ofFormat: format)) : nil)
    }

    private static let types = [
        ("Creature", "Creatures"), ("Planeswalker", "Planeswalkers"), ("Battle", "Battles"),
        ("Instant", "Instants"), ("Sorcery", "Sorceries"), ("Artifact", "Artifacts"),
        ("Enchantment", "Enchantments"), ("Land", "Lands"),
    ]

    private static func sections(_ rows: [Row]) -> [Section] {
        func title(_ row: Row) -> String {
            switch row.card.board {
            case .commander: return "Commander"
            case .side: return "Sideboard"
            case .maybe: return "Maybeboard"
            case .main:
                // The front face decides, and "Artifact Land" is a land.
                let type = row.facts?.type.components(separatedBy: " // ")[0] ?? ""
                if type.contains("Land"), !type.contains("Creature") { return "Lands" }
                return types.first { type.contains($0.0) }?.1 ?? "Other Cards"
            }
        }
        let grouped = Dictionary(grouping: rows, by: title)
        let order = ["Commander"] + types.map(\.1) + ["Other Cards", "Sideboard", "Maybeboard"]
        return order.compactMap { title in
            grouped[title].map { rows in
                Section(title: title, rows: rows.sorted {
                    let (a, b) = ($0.facts?.manaValue ?? 0, $1.facts?.manaValue ?? 0)
                    return a == b ? $0.card.name.localizedStandardCompare($1.card.name) == .orderedAscending : a < b
                })
            }
        }
    }

    // MARK: - Totals

    private var rows: [Row] { sections.flatMap(\.rows) }
    /// Whether every card's facts are known, so nothing is called missing too early.
    var hasLoaded: Bool { open?.cards.allSatisfy { facts[$0.cardID] != nil } ?? true }
    var needed: Int { rows.reduce(0) { $0 + ($1.card.board == .maybe ? 0 : $1.card.quantity) } }
    var missing: Int { rows.reduce(0) { $0 + $1.missing } }
    var problems: Int { rows.count { $0.problem != nil } }

    var summary: String {
        guard let open else { return "" }
        let side = open.count(.side), maybe = open.count(.maybe)
        let size = ["\(open.count(.commander, .main)) cards", side > 0 ? "\(side) in the sideboard" : nil,
                    maybe > 0 ? "\(maybe) maybe" : nil].compactMap { $0 }.joined(separator: ", ")
        guard needed > 0 else { return size }
        if missing == 0 { return "\(size). You have all of them." }
        let cost = rows.reduce(0) { $0 + ($1.price?.cents ?? 0) * $1.missing }
        let unpriced = rows.reduce(0) { $0 + ($1.price == nil ? $1.missing : 0) }
        let price = cost == 0 ? "" : ", from about \(session.currency.format(cost) as String)"
        return "\(size). You have \(needed - missing) and are missing \(missing)\(price)"
            + (unpriced > 0 && cost > 0 ? " plus \(unpriced) without a price." : ".")
    }

    var selectedPrinting: Printing? { rows.first { $0.id == selection }?.shown?.printing }

    func openShoppingList() {
        guard let open, hasLoaded else { return }
        // The same card can be missing from the main deck and the sideboard.
        var order: [String] = []
        var counts: [String: Int] = [:]
        for row in rows where row.missing > 0 {
            guard let id = row.cheapest?.id else { continue }
            if counts[id] == nil { order.append(id) }
            counts[id, default: 0] += row.missing
        }
        guard !order.isEmpty else { return }
        shoppingList = ShoppingListModel(
            subject: open.name, wanted: order.map { .init(printingID: $0, count: counts[$0]!) },
            includesSet: false, catalogue: catalogue, session: session, settings: settings)
    }

    // MARK: - Editing

    private func edit(_ name: String, _ change: (inout Deck) -> Void) {
        guard let before = open else { return }
        var deck = before
        change(&deck)
        if deck != before { save(deck, replacing: before, name) }
    }

    private func save(_ deck: Deck, replacing before: Deck?, _ name: String) {
        do {
            let after = try session.save(deck)
            edits.append((name, before, after))
            decks = try session.decks()
            message = nil
            openID = after.id
            arrange()
        } catch {
            message = .init(text: "Not saved: \(error.localizedDescription)", isProblem: true)
        }
    }

    func create(_ deck: Deck) { save(deck, replacing: nil, "New Deck") }

    func startCreating() { creating = NewDeckModel(catalogue: catalogue, game: session.game) }

    func rename(_ name: String) { edit("Rename") { $0.name = name } }

    func setFormat(_ format: String) { edit("Format Change") { $0.format = format } }

    func duplicate() {
        guard let open else { return }
        var copy = Deck(name: "\(open.name) copy", format: open.format, cards: open.cards)
        copy.pictureCardID = open.pictureCardID
        save(copy, replacing: nil, "Copy")
    }

    func delete() {
        guard let open else { return }
        do {
            try session.deleteDeck(open.id)
            edits.append(("Removal", open, nil))
            decks = try session.decks()
            openID = decks.first?.id
            arrange()
            message = .init(text: "Deleted \(open.name). ⌘Z brings it back.")
        } catch {
            message = .init(text: "Not deleted: \(error.localizedDescription)", isProblem: true)
        }
    }

    /// Zero takes the card out.
    func setQuantity(_ quantity: Int, of row: Row) {
        edit("Quantity Change") { deck in
            guard let index = deck.cards.firstIndex(where: { $0.id == row.id }) else { return }
            if quantity > 0 { deck.cards[index].quantity = quantity } else { deck.cards.remove(at: index) }
        }
    }

    func move(_ row: Row, to board: Deck.Board) {
        edit("Move") { deck in
            guard let index = deck.cards.firstIndex(where: { $0.id == row.id }) else { return }
            var card = deck.cards.remove(at: index)
            card.board = board
            deck.add(card)
        }
    }

    func add(_ printing: Printing) {
        edit("Added Card") {
            $0.add(Deck.Card(cardID: printing.cardID, name: printing.name, board: addBoard, quantity: 1))
        }
        guard message?.isProblem != true else { return }
        addText = ""
        message = .init(text: "Added \(printing.name).")
    }

    /// Adds what's typed, if it's clear which card that is.
    func addFirst() async {
        await searching?.value
        if let first = found.first { add(first) }
    }

    private func search() {
        searching?.cancel()
        let text = addText.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return found = [] }
        let query = addsOnlyOwned ? "is:owned (\(text))" : text
        searching = Task {
            do {
                let results = try await catalogue.find(query, owned: Array(session.owned.keys), limit: 50)
                guard !Task.isCancelled else { return }
                var seen: Set<String> = []
                found = Array(results.printings.filter { seen.insert($0.cardID).inserted }.prefix(8))
            } catch {
                guard !Task.isCancelled else { return }
                message = .init(text: error.localizedDescription, isProblem: true)
            }
        }
    }

    // MARK: - Undo

    func undo() {
        guard let last = edits.popLast() else { return }
        do {
            if let before = last.before {
                _ = try session.save(before)
            } else if let after = last.after {
                try session.deleteDeck(after.id)
            }
            decks = try session.decks()
            openID = last.before?.id ?? decks.first?.id
            arrange()
            message = .init(text: "Undid the \(last.name.lowercased()).")
        } catch {
            message = .init(text: error.localizedDescription, isProblem: true)
        }
    }

    // MARK: - Text

    /// The open deck as MTG Arena writes it, which most sites read.
    var text: String {
        guard let open else { return "" }
        let titles: [Deck.Board: String] = [
            .commander: "Commander", .main: "Deck", .side: "Sideboard", .maybe: "Maybeboard",
        ]
        return Deck.Board.allCases.compactMap { board in
            let cards = open.cards.filter { $0.board == board }
            guard !cards.isEmpty else { return nil }
            return ([titles[board]!] + cards.map { card in
                let printing = facts[card.cardID]?.printings.first { $0.id == card.printingID }?.printing
                return "\(card.quantity) \(card.name)"
                    + (printing.map { " (\($0.setCode.uppercased())) \($0.collectorNumber)" } ?? "")
            }).joined(separator: "\n")
        }.joined(separator: "\n\n")
    }
}

/// A deck being made, empty or from a list.
@MainActor @Observable
final class NewDeckModel: Identifiable {
    var name = ""
    var format = ""
    var text = "" { didSet { if text != oldValue { read() } } }
    private(set) var cards: [Deck.Card] = []
    /// Lines that no card was found for.
    private(set) var unknown: [String] = []
    private(set) var isReading = false
    private(set) var problem: String?
    let game: Game

    private let catalogue: Catalogue
    private var reading: Task<Void, Never>?

    init(catalogue: Catalogue, game: Game) {
        self.catalogue = catalogue
        self.game = game
    }

    var count: Int { cards.reduce(0) { $0 + $1.quantity } }

    func open(_ file: URL) {
        do {
            let data = try Data(contentsOf: file)
            text = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
            if name.isEmpty { name = file.deletingPathExtension().lastPathComponent }
        } catch {
            problem = error.localizedDescription
        }
    }

    private func read() {
        reading?.cancel()
        problem = nil
        let list = DeckList(text)
        guard !list.lines.isEmpty else {
            (cards, unknown, isReading) = ([], list.unread, false)
            return
        }
        isReading = true
        reading = Task {
            // Not at every key while a list is typed by hand.
            try? await Task.sleep(for: .milliseconds(200))
            var deck = Deck(name: "")
            var unknown = list.unread
            do {
                for line in list.lines {
                    if Task.isCancelled { return }
                    if let card = try await catalogue.deckCard(
                        named: line.name, setCode: line.setCode, number: line.collectorNumber) {
                        deck.add(Deck.Card(cardID: card.cardID, name: card.name, printingID: card.printingID,
                                           board: line.board, quantity: line.quantity))
                    } else {
                        unknown.append("\(line.quantity) \(line.name)")
                    }
                }
            } catch {
                problem = error.localizedDescription
            }
            if Task.isCancelled { return }
            if name.isEmpty, let itsName = list.name { name = itsName }
            if format.isEmpty, deck.count(.commander) > 0 { format = "commander" }
            (cards, self.unknown, isReading) = (deck.cards, unknown, false)
        }
    }

    func finishReading() async { await reading?.value }

    var deck: Deck {
        let name = name.trimmingCharacters(in: .whitespaces)
        return Deck(name: name.isEmpty ? "New deck" : name, format: format, cards: cards)
    }
}
