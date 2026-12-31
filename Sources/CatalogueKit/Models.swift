import Foundation

/// Facts only Magic cards have. Another game gets its own type.
public struct MagicFacts: Codable, Sendable, Equatable {
    public var colors: [String]
    public var manaCost: String?
    public var type: String?
}

/// Addresses of one face's image, for grids and for large display.
public struct PrintingImage: Codable, Sendable, Equatable {
    public var grid: String
    public var display: String

    /// The address of only the art, if there is one.
    public var art: String? {
        grid.contains("/grid/") ? grid.replacing("/grid/", with: "/art/", maxReplacements: 1) : nil
    }
}

/// One version of a card: a particular number in a particular set.
public struct Printing: Identifiable, Sendable, Equatable {
    public var id: String
    public var cardID: String
    public var name: String
    public var setCode: String
    public var setName: String
    public var collectorNumber: String
    public var releasedAt: String
    public var language: String
    public var rarity: String
    public var artist: String?
    public var finishes: [String]
    public var images: [PrintingImage]
}

/// What one copy of a printing sells for, whatever its condition or language.
public struct Price: Sendable, Equatable {
    public var finish: String
    public var currency: String
    public var cents: Int
}

/// A printing with everything the catalogue knows about it.
public struct CataloguedCard: Identifiable, Sendable, Equatable {
    public var id: String { printing.id }
    public var printing: Printing
    public var facts: MagicFacts
    public var setReleasedAt: String
    public var prices: [Price]

    /// In cents, or nil if there's no price for this finish in this currency.
    public func price(finish: String, currency: String) -> Int? {
        prices.first { $0.finish == finish && $0.currency == currency }?.cents
    }
}

public struct SearchResults: Sendable, Equatable {
    public var printings: [Printing] = []
    /// Whether the first printing is what was asked for. False when nothing was typed, or when a
    /// typed number doesn't exist and the printings only have numbers that start with it.
    public var firstIsMatch = false
    /// How many there are, if filters found more than are listed. Nil without filters.
    public var total: Int?
    /// Parts of the search that weren't understood.
    public var problems: [String] = []
}

public struct CardSet: Identifiable, Sendable, Equatable {
    public var code: String
    public var name: String
    public var releasedAt: String
    /// The address of the set's symbol, an SVG in black.
    public var icon: String?
    public var id: String { code }
}

/// How much of a set is in a collection. Copies and finishes of one printing count once.
public struct SetProgress: Identifiable, Sendable, Equatable {
    public var set: CardSet
    public var printings: Int
    public var ownedPrintings: Int
    /// Different cards, however many printings of each the set has.
    public var cards: Int
    public var ownedCards: Int
    public var id: String { self.set.code }
}

public struct CatalogueInfo: Sendable, Equatable {
    public var printingCount: Int
    /// When Scryfall produced the data, which is also the date of the prices.
    public var sourceDate: Date
}
