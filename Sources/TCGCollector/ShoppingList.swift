import CatalogueKit
import CollectionKit
import Foundation
import Observation

/// Cards as text to paste into a shop's wants or wish list.
enum ShoppingFormat: String, CaseIterable, Identifiable {
    case cardmarket = "Cardmarket", cardTrader = "CardTrader"
    var id: Self { self }

    /// Cardmarket is said to take 150 lines at a time. Its help doesn't give a number.
    var linesPerPaste: Int { self == .cardmarket ? 150 : .max }

    /// One line for each different text. Printings that can't be told apart are added up.
    func lines(_ cards: [CataloguedCard], counts: [Int]? = nil, includesSet: Bool) -> [String] {
        var order: [String] = []
        var amounts: [String: Int] = [:]
        for (index, card) in cards.enumerated() {
            let text = line(card, includesSet: includesSet)
            if amounts[text] == nil { order.append(text) }
            amounts[text, default: 0] += counts?[index] ?? 1
        }
        return order.map { "\(amounts[$0]!) \($0)" }
    }

    private func line(_ card: CataloguedCard, includesSet: Bool) -> String {
        let printing = card.printing
        switch self {
        case .cardmarket:
            let name = Self.withoutRepeat(printing.name)
            return includesSet ? "\(name) (\(printing.setName))" : name
        case .cardTrader:
            // MTG Arena's style, which names split cards in full and others by their front.
            let name = Self.isSplit(card) ? printing.name : Self.halves(printing.name)[0]
            return includesSet
                ? "\(name) (\(printing.setCode.uppercased())) \(printing.collectorNumber)" : name
        }
    }

    private static func halves(_ text: String) -> [String] { text.components(separatedBy: " // ") }

    /// Some cards have the same name on both sides, as in "Sol Ring // Sol Ring".
    private static func withoutRepeat(_ name: String) -> String {
        Set(halves(name)).count == 1 ? halves(name)[0] : name
    }

    /// Whether both halves are on the front, like Fire // Ice or a Room.
    private static func isSplit(_ card: CataloguedCard) -> Bool {
        guard card.printing.images.count < 2, Set(halves(card.printing.name)).count > 1,
              let type = card.facts.type else { return false }
        return halves(type).allSatisfy {
            ($0.contains("Instant") || $0.contains("Sorcery") || $0.contains("Room"))
                && !$0.contains("Adventure") && !$0.contains("Omen")
        }
    }
}

/// The cards missing from a set or a deck, and which of them to buy.
@MainActor @Observable
final class ShoppingListModel: Identifiable {
    struct Item: Identifiable, Equatable {
        var card: CataloguedCard
        /// The price of the first finish that has one.
        var price: FinishPrice?
        /// How many are missing.
        var count = 1
        var id: String { card.id }
    }

    enum Sort: String, CaseIterable, Identifiable {
        case usual = "In Order", cheapest = "Cheapest", dearest = "Most Expensive"
        var id: Self { self }
    }

    struct Wanted { var printingID: String; var count = 1 }

    /// What the cards are missing from.
    let subject: String
    let session: CollectionSession
    var format: ShoppingFormat {
        didSet { settings.set(format.rawValue, forKey: "shoppingFormat") }
    }
    /// Off when any printing will do, or a shop doesn't recognise the set's name.
    var includesSet: Bool
    var sort = Sort.usual
    /// The most to pay for one card, as typed. Empty means any price.
    var limitText = ""
    /// Cards unticked by hand.
    private(set) var excluded: Set<String> = []
    private(set) var hasLoaded = false
    private(set) var problem: String?

    private let wanted: [Wanted]
    private let catalogue: Catalogue
    private let settings: UserDefaults
    private var cards: [(card: CataloguedCard, count: Int)] = []

    init(
        subject: String, wanted: [Wanted], includesSet: Bool = true, catalogue: Catalogue,
        session: CollectionSession, settings: UserDefaults
    ) {
        self.subject = subject
        self.wanted = wanted
        self.includesSet = includesSet
        self.catalogue = catalogue
        self.session = session
        self.settings = settings
        format = settings.string(forKey: "shoppingFormat").flatMap(ShoppingFormat.init) ?? .cardmarket
    }

    func load() async {
        do {
            let found = try await catalogue.cards(withIDs: wanted.map(\.printingID))
            cards = wanted.compactMap { wanted in found[wanted.printingID].map { ($0, wanted.count) } }
        } catch {
            problem = error.localizedDescription
        }
        hasLoaded = true
    }

    /// Whether numbers alone don't say which cards they are.
    var mixesSets: Bool { Set(cards.map(\.card.printing.setCode)).count > 1 }

    /// In cents, or nil if nothing usable is typed.
    var limit: Int? { Currency.cents(from: limitText) }

    var limitIsUnclear: Bool {
        !limitText.trimmingCharacters(in: .whitespaces).isEmpty && limit == nil
    }

    /// The cards within the price limit. With a limit, cards without a price are left out,
    /// because they could cost anything.
    var items: [Item] {
        let limit = limit
        let items = cards
            .map { Item(card: $0.card, price: $0.card.firstPrice(game: session.game, currency: session.currency), count: $0.count) }
            .filter { item in limit.map { item.price != nil && item.price!.cents <= $0 } ?? true }
        switch sort {
        case .usual: return items
        case .cheapest: return items.sorted { ($0.price?.cents ?? .max) < ($1.price?.cents ?? .max) }
        case .dearest: return items.sorted { ($0.price?.cents ?? -1) > ($1.price?.cents ?? -1) }
        }
    }

    func isIncluded(_ item: Item) -> Bool { !excluded.contains(item.id) }

    func setIncluded(_ isIncluded: Bool, _ item: Item) {
        if isIncluded { excluded.remove(item.id) } else { excluded.insert(item.id) }
    }

    func includeAll(_ isIncluded: Bool) {
        if isIncluded { excluded = [] } else { excluded = Set(cards.map(\.card.id)) }
    }

    var chosen: [Item] { items.filter(isIncluded) }

    var summary: String {
        let chosen = chosen
        if chosen.isEmpty { return "No cards chosen" }
        let count = chosen.reduce(0) { $0 + $1.count }
        let unpriced = chosen.reduce(0) { $0 + ($1.price == nil ? $1.count : 0) }
        let cards = "\(count.formatted()) \(count == 1 ? "card" : "cards")"
        if unpriced == count { return "\(cards), none with a price" }
        let total = "\(cards), about \(session.currency.format(chosen.reduce(0) { $0 + ($1.price?.cents ?? 0) * $1.count }) as String)"
        return unpriced == 0 ? total : "\(total) plus \(unpriced.formatted()) without a price"
    }

    var lines: [String] {
        let chosen = chosen
        return format.lines(chosen.map(\.card), counts: chosen.map(\.count), includesSet: includesSet)
    }

    /// The lines in parts small enough to paste at once.
    var parts: [Range<Int>] {
        let count = lines.count
        let size = min(format.linesPerPaste, max(count, 1))
        return stride(from: 0, to: count, by: size).map { $0..<min($0 + size, count) }
    }

    func text(_ part: Range<Int>? = nil) -> String {
        let lines = lines
        return (part.map { Array(lines[$0]) } ?? lines).joined(separator: "\n")
    }
}
