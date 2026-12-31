import CatalogueKit
import CollectionKit
import Foundation

/// An entry in the collection with what the catalogue knows about its card, prepared for
/// sorting and searching.
struct CollectionItem: Identifiable, Equatable {
    var entry: CollectionEntry
    /// Nil when the catalogue no longer has this printing.
    var card: CataloguedCard?

    var name: String
    var setAndNumber: String
    var conditionRank: Int
    var finish: String
    var language: String
    var rarityRank: Int
    /// What one copy sells for, in cents of the chosen currency.
    var price: Int?
    /// How that compares with the price paid, if both are known.
    var change: PriceChange?
    fileprivate var searchable: String

    var id: Int64 { entry.id }
    var quantity: Int { entry.quantity }
    var addedAt: Date { entry.addedAt }
    /// Puts cards without a price below the cheapest.
    var priceRank: Int { price ?? -1 }
    var paidRank: Int { entry.details.paid?.cents ?? -1 }
    var changeRank: Int { change?.cents ?? .min }

    static let rarities = ["common", "uncommon", "rare", "mythic", "special", "bonus"]

    init(entry: CollectionEntry, card: CataloguedCard?, game: Game, currency: Currency) {
        self.entry = entry
        self.card = card
        name = entry.card.name
        // Sets in release order, then cards in number order.
        let digits = entry.card.collectorNumber.drop { !$0.isNumber }.prefix { $0.isNumber }
        let padded = String(repeating: "0", count: max(0, 8 - digits.count)) + digits
        setAndNumber = "\(card?.setReleasedAt ?? "") \(entry.card.setCode) \(padded) \(entry.card.collectorNumber)"
        conditionRank = game.conditions.firstIndex { $0.id == entry.details.condition } ?? .max
        finish = game.name(ofFinish: entry.details.finish)
        language = game.name(ofLanguage: entry.details.language)
        rarityRank = Self.rarities.firstIndex(of: card?.printing.rarity ?? "") ?? .max
        price = card?.price(finish: entry.details.finish, currency: currency.rawValue)
        change = PriceChange(paid: entry.details.paid, card: card, finish: entry.details.finish)
        searchable = Self.plain([
            entry.card.name, entry.card.setName, entry.card.setCode,
            entry.card.collectorNumber, card?.facts.type ?? "", entry.notes,
        ].joined(separator: " "))
    }

    /// Lowercase, without accents or apostrophes, so "urzas" and "seance" find their cards.
    private static func plain(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .filter { $0 != "'" && $0 != "’" }
    }

    static func searchWords(_ text: String) -> [String] {
        plain(text).split(whereSeparator: \.isWhitespace).map(String.init)
    }

    func matches(_ words: [String]) -> Bool {
        words.allSatisfy { searchable.contains($0) }
    }
}

/// Which cards to show. Nil means any.
struct CollectionFilters: Equatable {
    enum Color: String, CaseIterable, Identifiable {
        case white = "W", blue = "U", black = "B", red = "R", green = "G"
        case multicolour, colourless
        var id: Self { self }

        var name: String {
            switch self {
            case .white: "White"
            case .blue: "Blue"
            case .black: "Black"
            case .red: "Red"
            case .green: "Green"
            case .multicolour: "Multicolour"
            case .colourless: "Colourless"
            }
        }

        func matches(_ colors: [String]) -> Bool {
            switch self {
            case .multicolour: colors.count > 1
            case .colourless: colors.isEmpty
            default: colors.contains(rawValue)
            }
        }
    }

    var setCode: String?
    var color: Color?
    var rarity: String?
    var condition: String?
    var language: String?
    var finish: String?

    func matches(_ item: CollectionItem) -> Bool {
        let details = item.entry.details
        if let setCode, item.entry.card.setCode != setCode { return false }
        if let condition, details.condition != condition { return false }
        if let language, details.language != language { return false }
        if let finish, details.finish != finish { return false }
        if let rarity, item.card?.printing.rarity != rarity { return false }
        if let color {
            guard let colors = item.card?.facts.colors, color.matches(colors) else { return false }
        }
        return true
    }
}
