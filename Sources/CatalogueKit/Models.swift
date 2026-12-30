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

public struct CatalogueInfo: Sendable, Equatable {
    public var printingCount: Int
    /// When Scryfall produced the data, which is also the date of the prices.
    public var sourceDate: Date
}
