import Foundation
import GRDB

/// Builds a catalogue database from Scryfall's daily file of card printings.
enum CatalogueImporter {
    static let game = "magic"
    static let source = "scryfall"

    /// - Parameters:
    ///   - file: gzipped JSON Lines, one card object per line.
    ///   - database: where to create the catalogue. Nothing may exist there yet.
    ///   - progress: called now and then with the number of printings added.
    static func build(
        from file: URL,
        to database: URL,
        sourceDate: Date,
        progress: (Int) -> Void = { _ in }
    ) throws {
        let queue = try DatabaseQueue(path: database.path)
        // A failed build is thrown away, so it needs no crash protection.
        try queue.writeWithoutTransaction { db in
            try db.execute(sql: "PRAGMA journal_mode = OFF; PRAGMA synchronous = OFF;")
        }
        try queue.write { db in
            try CatalogueSchema.create(in: db)
            var writer = try Writer(db: db, sourceDate: sourceDate)
            let reader = try GzipLineReader(url: file)
            let decoder = JSONDecoder()
            var lines = 0
            var unreadable = 0

            while let line = try autoreleasepool(invoking: { try reader.next() }) {
                if line.isEmpty { continue }
                lines += 1
                try autoreleasepool {
                    guard let card = try? decoder.decode(ScryfallCard.self, from: line) else {
                        unreadable += 1
                        return
                    }
                    if card.isPaper { try writer.add(card) }
                }
                if lines.isMultiple(of: 1000) {
                    try Task.checkCancellation()
                    progress(writer.printingCount)
                }
            }

            // One odd card shouldn't block an update, but a changed format should.
            guard writer.printingCount > 0, unreadable * 100 <= lines else {
                throw CatalogueError.unexpectedFormat
            }
            try writer.finish()
            try CatalogueSchema.createIndexes(in: db)
        }
        try queue.writeWithoutTransaction { try $0.execute(sql: "PRAGMA optimize") }
        try queue.close()
    }

    private struct Writer {
        let db: Database
        let sourceDate: Date
        let encoder = JSONEncoder()
        let insertSet, insertCard, insertPrinting, insertPrice: Statement

        var printingCount = 0
        var sets: [String: Int64] = [:]
        var cards: [String: CardRow] = [:]

        struct CardRow {
            var id: Int64
            var name: String
            var otherNames: Set<String>
        }

        init(db: Database, sourceDate: Date) throws {
            self.db = db
            self.sourceDate = sourceDate
            insertSet = try db.makeStatement(sql: """
                INSERT INTO card_set (game, code, name, released_at) VALUES (?, ?, ?, ?)
                """)
            insertCard = try db.makeStatement(sql: """
                INSERT INTO card (game, source_id, name, popularity, facts) VALUES (?, ?, ?, ?, ?)
                """)
            insertPrinting = try db.makeStatement(sql: """
                INSERT INTO printing (source, source_id, card_id, set_id, collector_number,
                    released_at, language, rarity, artist, finishes, images)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """)
            insertPrice = try db.makeStatement(sql: """
                INSERT INTO price (printing_id, finish, currency, cents, source, date)
                VALUES (?, ?, ?, ?, ?, ?)
                """)
        }

        mutating func add(_ card: ScryfallCard) throws {
            let setID = try setID(for: card)
            let cardID = try cardID(for: card)
            try insertPrinting.execute(arguments: [
                source, card.id, cardID, setID, card.collectorNumber, card.releasedAt,
                card.lang, card.rarity, card.artist, card.finishes.joined(separator: ","),
                try json(card.images),
            ])
            let printingID = db.lastInsertedRowID
            for price in card.priceList {
                try insertPrice.execute(arguments: [
                    printingID, price.finish, price.currency, price.cents, source, sourceDate,
                ])
            }
            printingCount += 1
        }

        func finish() throws {
            let insertSearch = try db.makeStatement(sql: """
                INSERT INTO card_search (rowid, name, other_names) VALUES (?, ?, ?)
                """)
            for card in cards.values {
                var names = card.otherNames
                // Lets "urzas" find "Urza's".
                let plain = card.name.filter { $0 != "'" && $0 != "’" }
                if plain != card.name { names.insert(plain) }
                try insertSearch.execute(arguments: [
                    card.id, card.name, names.sorted().joined(separator: " / "),
                ])
            }
            try db.execute(
                sql: "INSERT INTO info (printing_count, source_date) VALUES (?, ?)",
                arguments: [printingCount, sourceDate]
            )
            // A set's date is that of its first printing.
            try db.execute(sql: """
                UPDATE card_set SET released_at =
                    (SELECT min(released_at) FROM printing WHERE set_id = card_set.id)
                """)
        }

        private mutating func setID(for card: ScryfallCard) throws -> Int64 {
            if let id = sets[card.set] { return id }
            try insertSet.execute(arguments: [game, card.set, card.setName, card.releasedAt])
            sets[card.set] = db.lastInsertedRowID
            return db.lastInsertedRowID
        }

        private mutating func cardID(for card: ScryfallCard) throws -> Int64 {
            if let row = cards[card.cardID] {
                cards[card.cardID]!.otherNames.formUnion(card.otherNames)
                return row.id
            }
            try insertCard.execute(arguments: [
                game, card.cardID, card.name, card.edhrecRank, try json(card.facts),
            ])
            let id = db.lastInsertedRowID
            cards[card.cardID] = CardRow(id: id, name: card.name, otherNames: Set(card.otherNames))
            return id
        }

        private func json(_ value: some Encodable) throws -> String {
            String(decoding: try encoder.encode(value), as: UTF8.self)
        }
    }
}
