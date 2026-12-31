import Foundation
import GRDB

/// What one side or half of a card says.
public struct CardFace: Codable, Sendable, Equatable {
    public var name: String
    /// Written like "{2}{W/U}".
    public var manaCost: String?
    public var type: String?
    /// The current official wording, with symbols written like "{T}".
    public var text: String?
    public var power: String?
    public var toughness: String?
    public var loyalty: String?
    public var defense: String?
    /// Only when the sides have their own, as on cards that transform.
    public var colors: [String]?
}

/// An official explanation of how a card works.
public struct Ruling: Sendable, Equatable {
    /// Written like 2026-12-30.
    public var date: String
    public var text: String
}

/// How a card works, which is the same for every printing of it.
public struct CardRules: Sendable, Equatable {
    public var faces: [CardFace]
    public var manaValue: Double
    public var colorIdentity: [String]
    public var keywords: [String]
    /// "legal", "restricted" or "banned" by format. Formats where it isn't legal are left out.
    public var legalities: [String: String]
    /// Oldest first.
    public var rulings: [Ruling]
}

extension Catalogue {
    /// Nil if the catalogue doesn't have the card.
    public func rules(ofCard cardID: String) async throws -> CardRules? {
        try await database.read { db in
            guard let row = try Row.fetchOne(db, sql: """
                SELECT card_rules.* FROM card
                JOIN card_rules ON card_rules.card_id = card.id WHERE card.source_id = ?
                """, arguments: [cardID]) else { return nil }
            func decoded<Value: Decodable>(_ column: String) throws -> Value {
                let text: String = row[column]
                return try JSONDecoder().decode(Value.self, from: Data(text.utf8))
            }
            let rulings = try Row.fetchAll(db, sql: """
                SELECT ruling.date, ruling_text.text FROM ruling
                JOIN ruling_text ON ruling_text.id = ruling.text_id
                WHERE ruling.card_id = ? ORDER BY ruling.date, ruling.rowid
                """, arguments: [row["card_id"] as Int64])
            return CardRules(
                faces: try decoded("faces"), manaValue: row["mana_value"],
                colorIdentity: try decoded("color_identity"), keywords: try decoded("keywords"),
                legalities: try decoded("legalities"),
                rulings: rulings.map { Ruling(date: $0["date"], text: $0["text"]) })
        }
    }

    /// The story text on a printing, in the order of its faces. Empty for a face without any.
    public func flavorText(ofPrinting id: String) async throws -> [String] {
        try await database.read { db in
            let text = try String.fetchOne(
                db, sql: "SELECT flavor_text FROM printing WHERE source = ? AND source_id = ?",
                arguments: [CatalogueImporter.source, id])
            return try text.map { try JSONDecoder().decode([String].self, from: Data($0.utf8)) } ?? []
        }
    }
}
