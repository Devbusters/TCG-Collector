import Foundation
import GRDB

/// A list of cards to play with. It's separate from the collection, so it can have cards that
/// aren't owned.
public struct Deck: Identifiable, Sendable, Equatable {
    public enum Board: String, CaseIterable, Sendable, Identifiable {
        case commander, main, side, maybe
        public var id: Self { self }
    }

    public struct Card: Sendable, Equatable, Identifiable {
        /// The source's ID of the card, whatever its printing.
        public var cardID: String
        public var name: String
        /// A particular printing, if one was asked for.
        public var printingID: String?
        public var board: Board
        public var quantity: Int

        public var id: String { "\(board.rawValue) \(cardID) \(printingID ?? "")" }

        public init(cardID: String, name: String, printingID: String? = nil, board: Board, quantity: Int) {
            self.cardID = cardID
            self.name = name
            self.printingID = printingID
            self.board = board
            self.quantity = quantity
        }
    }

    /// Zero until it's saved.
    public var id: Int64
    public var name: String
    /// As the source names it, like "modern". Empty if it's for none.
    public var format: String
    public var cards: [Card]
    /// The card whose art stands for the deck. If it's nil, or not in the deck, the app picks one.
    public var pictureCardID: String?
    public var createdAt: Date

    public init(name: String, format: String = "", cards: [Card] = [], createdAt: Date = .now) {
        id = 0
        self.name = name
        self.format = format
        self.cards = []
        self.createdAt = createdAt
        for card in cards { add(card) }
    }

    /// Adds copies, joining the same card on the same board.
    public mutating func add(_ card: Card) {
        if let index = cards.firstIndex(where: { $0.id == card.id }) {
            cards[index].quantity += card.quantity
        } else {
            cards.append(card)
        }
    }

    public func count(_ boards: Board...) -> Int {
        cards.reduce(0) { boards.contains($1.board) ? $0 + $1.quantity : $0 }
    }
}

extension CollectionStore {
    /// By name.
    public func decks(game: String, source: String) throws -> [Deck] {
        try database.read { db in
            let cards = Dictionary(
                grouping: try Row.fetchAll(db, sql: "SELECT * FROM deck_card ORDER BY deck_id, position"),
                by: { $0["deck_id"] as Int64 })
            return try Row.fetchAll(
                db, sql: "SELECT * FROM deck WHERE game = ? AND source = ? ORDER BY id",
                arguments: [game, source]
            ).map { row in
                var deck = Deck(name: row["name"], format: row["format"], createdAt: row["created_at"])
                deck.id = row["id"]
                deck.pictureCardID = row["picture_card_id"]
                deck.cards = (cards[deck.id] ?? []).map {
                    Deck.Card(
                        cardID: $0["card_id"], name: $0["card_name"], printingID: $0["printing_id"],
                        board: Deck.Board(rawValue: $0["board"]) ?? .main, quantity: $0["quantity"])
                }
                return deck
            }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
    }

    /// Saves the whole deck. One without an ID is new and gets one.
    /// - Returns: the deck as it's saved.
    @discardableResult
    public func save(_ deck: Deck, game: String, source: String) throws -> Deck {
        try database.write { db in
            try db.execute(sql: """
                INSERT INTO deck (id, game, source, name, format, created_at, picture_card_id)
                VALUES (?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT (id) DO UPDATE SET name = excluded.name, format = excluded.format,
                    picture_card_id = excluded.picture_card_id
                """, arguments: [
                    deck.id == 0 ? nil : deck.id, game, source, deck.name, deck.format, deck.createdAt,
                    deck.pictureCardID,
                ])
            var deck = deck
            if deck.id == 0 { deck.id = db.lastInsertedRowID }
            deck.cards.removeAll { $0.quantity <= 0 }
            try db.execute(sql: "DELETE FROM deck_card WHERE deck_id = ?", arguments: [deck.id])
            for (position, card) in deck.cards.enumerated() {
                try db.execute(sql: """
                    INSERT INTO deck_card
                        (deck_id, position, card_id, card_name, printing_id, board, quantity)
                    VALUES (?, ?, ?, ?, ?, ?, ?)
                    """, arguments: [
                        deck.id, position, card.cardID, card.name, card.printingID,
                        card.board.rawValue, card.quantity,
                    ])
            }
            return deck
        }
    }

    public func deleteDeck(_ id: Int64) throws {
        try database.write { try $0.execute(sql: "DELETE FROM deck WHERE id = ?", arguments: [id]) }
    }
}
