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
    func lines(_ cards: [CataloguedCard], includesSet: Bool) -> [String] {
        var order: [String] = []
        var amounts: [String: Int] = [:]
        for card in cards {
            let text = line(card, includesSet: includesSet)
            if amounts[text] == nil { order.append(text) }
            amounts[text, default: 0] += 1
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

/// The cards missing from a set, and which of them to buy.
@MainActor @Observable
final class ShoppingListModel: Identifiable {
    struct Item: Identifiable, Equatable {
        var card: CataloguedCard
        /// The price of the first finish that has one.
        var price: FinishPrice?
        var id: String { card.id }
    }

    enum Sort: String, CaseIterable, Identifiable {
        case number = "Number", cheapest = "Cheapest", dearest = "Most Expensive"
        var id: Self { self }
    }

    let set: CardSet
    let session: CollectionSession
    var format: ShoppingFormat {
        didSet { settings.set(format.rawValue, forKey: "shoppingFormat") }
    }
    /// Off when a shop doesn't recognise the set's name.
    var includesSet = true
    var sort = Sort.number
    /// The most to pay for one card, as typed. Empty means any price.
    var limitText = ""
    /// Cards unticked by hand.
    private(set) var excluded: Set<String> = []
    private(set) var hasLoaded = false
    private(set) var problem: String?

    private let printings: [Printing]
    private let catalogue: Catalogue
    private let settings: UserDefaults
    private var cards: [CataloguedCard] = []

    init(
        set: CardSet, printings: [Printing], catalogue: Catalogue, session: CollectionSession,
        settings: UserDefaults
    ) {
        self.set = set
        self.printings = printings
        self.catalogue = catalogue
        self.session = session
        self.settings = settings
        format = settings.string(forKey: "shoppingFormat").flatMap(ShoppingFormat.init) ?? .cardmarket
    }

    func load() async {
        do {
            let found = try await catalogue.cards(withIDs: printings.map(\.id))
            cards = printings.compactMap { found[$0.id] }
        } catch {
            problem = error.localizedDescription
        }
        hasLoaded = true
    }

    /// In cents, or nil if nothing usable is typed.
    var limit: Int? {
        let text = limitText.trimmingCharacters(in: .whitespaces).replacing(",", with: ".")
        guard text.wholeMatch(of: /\d{1,7}(\.\d{0,2})?/) != nil,
              let amount = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX"))
        else { return nil }
        return NSDecimalNumber(decimal: amount * 100).intValue
    }

    var limitIsUnclear: Bool {
        !limitText.trimmingCharacters(in: .whitespaces).isEmpty && limit == nil
    }

    /// The cards within the price limit. With a limit, cards without a price are left out,
    /// because they could cost anything.
    var items: [Item] {
        let limit = limit
        let items = cards
            .map { Item(card: $0, price: $0.firstPrice(game: session.game, currency: session.currency)) }
            .filter { item in limit.map { item.price != nil && item.price!.cents <= $0 } ?? true }
        switch sort {
        case .number: return items
        case .cheapest: return items.sorted { ($0.price?.cents ?? .max) < ($1.price?.cents ?? .max) }
        case .dearest: return items.sorted { ($0.price?.cents ?? -1) > ($1.price?.cents ?? -1) }
        }
    }

    func isIncluded(_ item: Item) -> Bool { !excluded.contains(item.id) }

    func setIncluded(_ isIncluded: Bool, _ item: Item) {
        if isIncluded { excluded.remove(item.id) } else { excluded.insert(item.id) }
    }

    func includeAll(_ isIncluded: Bool) {
        if isIncluded { excluded = [] } else { excluded = Set(cards.map(\.id)) }
    }

    var chosen: [Item] { items.filter(isIncluded) }

    var summary: String {
        let chosen = chosen
        if chosen.isEmpty { return "No cards chosen" }
        let prices = chosen.compactMap(\.price?.cents)
        let cards = "\(chosen.count.formatted()) \(chosen.count == 1 ? "card" : "cards")"
        if prices.isEmpty { return "\(cards), none with a price" }
        let total = "\(cards), about \(session.currency.format(prices.reduce(0, +)) as String)"
        let unpriced = chosen.count - prices.count
        return unpriced == 0 ? total : "\(total) plus \(unpriced.formatted()) without a price"
    }

    var lines: [String] { format.lines(chosen.map(\.card), includesSet: includesSet) }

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
