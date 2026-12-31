import Foundation
import GRDB

/// Builds a catalogue database from Scryfall's daily file of card printings.
enum CatalogueImporter {
    static let game = "magic"
    static let source = "scryfall"

    /// - Parameters:
    ///   - file: gzipped JSON Lines, one card object per line.
    ///   - rulings: the same, with one ruling per line.
    ///   - icons: the address of each set's symbol, by the set's code.
    ///   - database: where to create the catalogue. Nothing may exist there yet.
    ///   - progress: called now and then with the number of printings added.
    static func build(
        from file: URL,
        rulings: URL? = nil,
        icons: [String: String] = [:],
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
            var writer = try Writer(db: db, sourceDate: sourceDate, icons: icons)
            try read(file, as: ScryfallCard.self) { card, line in
                if card.isPaper { try writer.add(card) }
                if line.isMultiple(of: 1000) { progress(writer.printingCount) }
            }
            guard writer.printingCount > 0 else { throw CatalogueError.unexpectedFormat }
            if let rulings {
                try read(rulings, as: ScryfallRuling.self) { ruling, _ in try writer.add(ruling) }
            }
            try writer.finish()
            try CatalogueSchema.createIndexes(in: db)
        }
        try queue.writeWithoutTransaction { try $0.execute(sql: "PRAGMA optimize") }
        try queue.close()
    }

    private static func read<Value: Decodable>(
        _ file: URL, as type: Value.Type, use: (Value, Int) throws -> Void
    ) throws {
        let reader = try GzipLineReader(url: file)
        let decoder = JSONDecoder()
        var lines = 0
        var unreadable = 0
        while let line = try autoreleasepool(invoking: { try reader.next() }) {
            if line.isEmpty { continue }
            lines += 1
            try autoreleasepool {
                if let value = try? decoder.decode(type, from: line) {
                    try use(value, lines)
                } else {
                    unreadable += 1
                }
            }
            if lines.isMultiple(of: 1000) { try Task.checkCancellation() }
        }
        // One odd line shouldn't block an update, but a changed format should.
        guard lines > 0, unreadable * 100 <= lines else { throw CatalogueError.unexpectedFormat }
    }

    private struct Writer {
        let db: Database
        let sourceDate: Date
        let icons: [String: String]
        let encoder = JSONEncoder()
        let insertSet, insertCard, insertRules, insertPrinting, insertPrice: Statement
        let insertRuling, insertRulingText: Statement

        var printingCount = 0
        var sets: [String: Int64] = [:]
        var cards: [String: CardRow] = [:]
        var rulingTexts: [String: Int64] = [:]

        struct CardRow {
            var id: Int64
            var name: String
            var otherNames: Set<String>
            var isReversible: Bool
        }

        init(db: Database, sourceDate: Date, icons: [String: String]) throws {
            self.db = db
            self.icons = icons
            self.sourceDate = sourceDate
            insertSet = try db.makeStatement(sql: """
                INSERT INTO card_set (game, code, name, released_at, icon) VALUES (?, ?, ?, ?, ?)
                """)
            insertCard = try db.makeStatement(sql: """
                INSERT INTO card (game, source_id, name, popularity, facts) VALUES (?, ?, ?, ?, ?)
                """)
            insertRules = try db.makeStatement(sql: """
                INSERT OR REPLACE INTO card_rules
                    (card_id, faces, mana_value, color_identity, keywords, legalities)
                VALUES (?, ?, ?, ?, ?, ?)
                """)
            insertRuling = try db.makeStatement(sql: """
                INSERT INTO ruling (card_id, date, text_id) VALUES (?, ?, ?)
                """)
            insertRulingText = try db.makeStatement(sql: "INSERT INTO ruling_text (text) VALUES (?)")
            insertPrinting = try db.makeStatement(sql: """
                INSERT INTO printing (source, source_id, card_id, set_id, collector_number,
                    released_at, language, rarity, artist, finishes, images,
                    flavor_text)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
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
                try json(card.images), try card.flavorTexts.map(json),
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
            try insertSet.execute(arguments: [
                game, card.set, card.setName, card.releasedAt, icons[card.set],
            ])
            sets[card.set] = db.lastInsertedRowID
            return db.lastInsertedRowID
        }

        private mutating func cardID(for card: ScryfallCard) throws -> Int64 {
            if let row = cards[card.cardID] {
                cards[card.cardID]!.otherNames.formUnion(card.otherNames)
                // A reversible printing can pair two different cards, so any other one is a
                // better guide to what this card is.
                if row.isReversible, !card.isReversible {
                    try db.execute(
                        sql: "UPDATE card SET name = ?, facts = ? WHERE id = ?",
                        arguments: [card.name, try json(card.facts), row.id])
                    try writeRules(of: card, id: row.id)
                    cards[card.cardID]!.name = card.name
                    cards[card.cardID]!.isReversible = false
                }
                return row.id
            }
            try insertCard.execute(arguments: [
                game, card.cardID, card.name, card.edhrecRank, try json(card.facts),
            ])
            let id = db.lastInsertedRowID
            cards[card.cardID] = CardRow(
                id: id, name: card.name, otherNames: Set(card.otherNames),
                isReversible: card.isReversible)
            try writeRules(of: card, id: id)
            return id
        }

        private func writeRules(of card: ScryfallCard, id: Int64) throws {
            try insertRules.execute(arguments: [
                id, try json(card.rules), card.cmc ?? 0, try json(card.colorIdentity ?? []),
                try json(card.keywords ?? []),
                // Old School depends on the printing, so it can't be said of the card.
                try json((card.legalities ?? [:]).filter {
                    $0.value != "not_legal" && $0.key != "oldschool"
                }),
            ])
        }

        /// Leaves out rulings for cards that aren't in the catalogue, such as digital ones.
        mutating func add(_ ruling: ScryfallRuling) throws {
            guard let card = cards[ruling.oracleId] else { return }
            let textID: Int64
            if let known = rulingTexts[ruling.comment] {
                textID = known
            } else {
                try insertRulingText.execute(arguments: [ruling.comment])
                textID = db.lastInsertedRowID
                rulingTexts[ruling.comment] = textID
            }
            try insertRuling.execute(arguments: [card.id, ruling.publishedAt, textID])
        }

        private func json(_ value: some Encodable) throws -> String {
            String(decoding: try encoder.encode(value), as: UTF8.self)
        }
    }
}
