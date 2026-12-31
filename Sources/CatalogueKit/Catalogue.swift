import Foundation
import GRDB

/// The card data on this Mac, opened for reading. It never needs the network.
public struct Catalogue: Sendable {
    public let info: CatalogueInfo
    let file: URL
    let database: DatabaseQueue
    let indexCache = SearchIndexCache()

    /// Returns nil if there's no catalogue at `url`, or one this version can't use.
    init?(url: URL) {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        var configuration = Configuration()
        configuration.readonly = true
        guard let database = try? DatabaseQueue(path: url.path, configuration: configuration),
              let info = try? database.read({ db -> CatalogueInfo? in
                  guard try Int.fetchOne(db, sql: "PRAGMA user_version") == CatalogueSchema.version,
                        let row = try Row.fetchOne(db, sql: "SELECT * FROM info")
                  else { return nil }
                  return CatalogueInfo(
                      printingCount: row["printing_count"], sourceDate: row["source_date"])
              })
        else { return nil }
        file = url
        self.database = database
        self.info = info
    }

    /// Finds printings by set and number ("lea 161") or by part of a name ("light bol").
    /// With `setCode`, looks only in that set, where a number alone is enough ("161").
    /// Typing another set and number still finds that card. With no text, lists every card in
    /// the set, or the newest cards of all.
    public func search(
        _ text: String, inSet setCode: String? = nil, limit: Int = 200
    ) async throws -> SearchResults {
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        return try await database.read { db in
            if words.isEmpty {
                let printings = if let setCode {
                    try Self.printings(inSet: setCode, in: db)
                } else {
                    try Self.newestPrintings(limit: limit, in: db)
                }
                return SearchResults(printings: printings)
            }
            if let setCode, words.count == 1, words[0].contains(where: \.isNumber) {
                let numbered = try Self.printings(
                    set: setCode, number: words[0], limit: limit, in: db)
                if !numbered.printings.isEmpty { return numbered }
            }
            if words.count == 2 {
                let numbered = try Self.printings(
                    set: words[0], number: words[1], limit: limit, in: db)
                if !numbered.printings.isEmpty { return numbered }
            }
            let named = try Self.printings(
                named: words.joined(separator: " "), inSet: setCode, limit: limit, in: db)
            return SearchResults(printings: named, firstIsMatch: !named.isEmpty)
        }
    }

    /// Every set with paper cards, newest first.
    public func sets() async throws -> [CardSet] {
        try await database.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM card_set ORDER BY released_at DESC, name")
                .map(Self.set)
        }
    }

    private static func set(_ row: Row) -> CardSet {
        CardSet(code: row["code"], name: row["name"], releasedAt: row["released_at"], icon: row["icon"])
    }

    /// Every set, newest first, with how much of it these printings make up.
    /// - Parameter owned: the source's IDs of the printings in the collection.
    public func setProgress(owned: [String]) async throws -> [SetProgress] {
        let list = String(decoding: try JSONEncoder().encode(owned), as: UTF8.self)
        return try await database.read { db in
            try Row.fetchAll(db, sql: """
                WITH size AS (
                    SELECT set_id, count(*) AS printings, count(DISTINCT card_id) AS cards
                    FROM printing GROUP BY set_id
                ), owned AS (
                    SELECT set_id, count(DISTINCT printing.id) AS printings,
                        count(DISTINCT card_id) AS cards
                    FROM json_each(?) AS wanted
                    JOIN printing ON printing.source = '\(CatalogueImporter.source)'
                        AND printing.source_id = wanted.value
                    GROUP BY set_id
                )
                SELECT card_set.code, card_set.name, card_set.released_at, card_set.icon,
                    size.printings, size.cards,
                    coalesce(owned.printings, 0) AS owned_printings,
                    coalesce(owned.cards, 0) AS owned_cards
                FROM card_set
                JOIN size ON size.set_id = card_set.id
                LEFT JOIN owned ON owned.set_id = card_set.id
                ORDER BY card_set.released_at DESC, card_set.name
                """, arguments: [list]).map {
                    SetProgress(
                        set: Self.set($0),
                        printings: $0["printings"], ownedPrintings: $0["owned_printings"],
                        cards: $0["cards"], ownedCards: $0["owned_cards"])
                }
        }
    }

    /// Looks up printings by the source's ID. IDs the catalogue doesn't have are left out.
    public func cards(withIDs ids: [String]) async throws -> [String: CataloguedCard] {
        let list = String(decoding: try JSONEncoder().encode(ids), as: UTF8.self)
        let cards = try await cards(from: """
            json_each(?) AS wanted
            JOIN printing ON printing.source = '\(CatalogueImporter.source)'
                AND printing.source_id = wanted.value
            """, argument: list)
        return Dictionary(cards.map { ($0.printing.id, $0) }) { first, _ in first }
    }

    /// Every printing of a card, newest first.
    public func printings(ofCard cardID: String) async throws -> [CataloguedCard] {
        try await cards(from: """
            (SELECT id FROM card WHERE source_id = ?) AS wanted
            JOIN printing ON printing.card_id = wanted.id
            """, argument: cardID)
            .sorted {
                ($1.printing.releasedAt, $0.printing.setCode) < ($0.printing.releasedAt, $1.printing.setCode)
            }
    }

    /// - Parameter tables: where to find the printings. It has one argument.
    func cards(from tables: String, argument: String) async throws -> [CataloguedCard] {
        try await database.read { db in
            var prices: [Int64: [Price]] = [:]
            let priceRows = try Row.fetchCursor(db, sql: """
                SELECT price.printing_id, price.finish, price.currency, price.cents
                FROM \(tables)
                JOIN price ON price.printing_id = printing.id
                """, arguments: [argument])
            while let row = try priceRows.next() {
                prices[row["printing_id"], default: []].append(
                    Price(finish: row["finish"], currency: row["currency"], cents: row["cents"]))
            }
            let decoder = JSONDecoder()
            return try Row.fetchAll(db, sql: """
                \(Self.columns), card.facts, card_set.released_at AS set_released_at
                FROM \(tables)
                JOIN card_set ON card_set.id = printing.set_id
                JOIN card ON card.id = printing.card_id
                """, arguments: [argument]).map { row in
                    let facts: String = row["facts"]
                    return CataloguedCard(
                        printing: Self.printing(row),
                        facts: try decoder.decode(MagicFacts.self, from: Data(facts.utf8)),
                        setReleasedAt: row["set_released_at"],
                        prices: prices[row["id"]] ?? [])
                }
        }
    }

    static let columns = """
        SELECT printing.*, card.source_id AS card_source_id, card.name AS card_name,
            card_set.code AS set_code, card_set.name AS set_name
        """

    private static func printings(inSet setCode: String, in db: Database) throws -> [Printing] {
        try Row.fetchAll(db, sql: """
            \(columns)
            FROM card_set
            JOIN printing ON printing.set_id = card_set.id
            JOIN card ON card.id = printing.card_id
            WHERE card_set.code = ?
            ORDER BY CAST(printing.collector_number AS INTEGER), printing.collector_number
            """, arguments: [setCode]).map(printing)
    }

    /// Leaves out cards that aren't released yet.
    private static func newestPrintings(limit: Int, in db: Database) throws -> [Printing] {
        try Row.fetchAll(db, sql: """
            WITH newest AS MATERIALIZED (
                SELECT id FROM printing WHERE released_at <= date('now')
                ORDER BY released_at DESC, set_id, CAST(collector_number AS INTEGER), collector_number
                LIMIT ?
            )
            \(columns)
            FROM newest
            JOIN printing ON printing.id = newest.id
            JOIN card_set ON card_set.id = printing.set_id
            JOIN card ON card.id = printing.card_id
            ORDER BY printing.released_at DESC, printing.set_id,
                CAST(printing.collector_number AS INTEGER), printing.collector_number
            """, arguments: [limit]).map(printing)
    }

    /// The exact number first, then longer numbers that start with it.
    private static func printings(
        set: String, number: String, limit: Int, in db: Database
    ) throws -> SearchResults {
        // Cards often show the number padded, as in "0161".
        let unpadded = String(number.drop { $0 == "0" })
        let exact = unpadded.isEmpty ? number : unpadded
        let prefix = exact.replacing("\\", with: "\\\\")
            .replacing("%", with: "\\%").replacing("_", with: "\\_") + "%"
        let found = try Row.fetchAll(db, sql: """
            \(columns)
            FROM printing
            JOIN card_set ON card_set.id = printing.set_id
            JOIN card ON card.id = printing.card_id
            WHERE card_set.code = :set
                AND (printing.collector_number = :typed
                    OR printing.collector_number LIKE :prefix ESCAPE '\\')
            ORDER BY printing.collector_number IN (:typed, :exact) DESC,
                CAST(printing.collector_number AS INTEGER), printing.collector_number
            LIMIT :limit
            """, arguments: [
                "set": set, "typed": number, "exact": exact, "prefix": prefix, "limit": limit,
            ]).map(printing)
        let first = found.first?.collectorNumber.lowercased()
        return SearchResults(
            printings: found,
            firstIsMatch: first == number.lowercased() || first == exact.lowercased())
    }

    /// An exact name first, then the most played cards, newest printing first.
    private static func printings(
        named name: String, inSet setCode: String?, limit: Int, in db: Database
    ) throws -> [Printing] {
        guard let pattern = searchPattern(for: name) else { return [] }
        return try Row.fetchAll(db, sql: """
            WITH found AS MATERIALIZED (
                SELECT card.id, card.name = :name AS is_exact,
                    coalesce(card.popularity, 1000000) AS popularity
                FROM card_search
                JOIN card ON card.id = card_search.rowid
                WHERE card_search MATCH :pattern
                    AND (:set IS NULL OR EXISTS (
                        SELECT 1 FROM printing
                        JOIN card_set ON card_set.id = printing.set_id
                        WHERE printing.card_id = card.id AND card_set.code = :set))
                ORDER BY is_exact DESC, popularity, card.name
                LIMIT :limit
            )
            \(columns)
            FROM found
            JOIN card ON card.id = found.id
            JOIN printing ON printing.card_id = card.id
            JOIN card_set ON card_set.id = printing.set_id
            WHERE :set IS NULL OR card_set.code = :set
            ORDER BY found.is_exact DESC, found.popularity, card.name, card.id,
                printing.released_at DESC, card_set.code,
                CAST(printing.collector_number AS INTEGER), printing.collector_number
            LIMIT :limit
            """, arguments: [
                "name": name, "pattern": pattern, "set": setCode, "limit": limit,
            ]).map(printing)
    }

    /// Every word must appear, each as the start of a word in the name.
    /// Only letters and digits get through, so typed text can't act as search syntax.
    static func searchPattern(for text: String) -> String? {
        let words = text.split { !$0.isLetter && !$0.isNumber }
        return words.isEmpty ? nil : words.map { "\"\($0)\"*" }.joined(separator: " ")
    }

    static func printing(_ row: Row) -> Printing {
        let finishes: String = row["finishes"]
        let images: String = row["images"]
        return Printing(
            id: row["source_id"],
            cardID: row["card_source_id"],
            name: row["card_name"],
            setCode: row["set_code"],
            setName: row["set_name"],
            collectorNumber: row["collector_number"],
            releasedAt: row["released_at"],
            language: row["language"],
            rarity: row["rarity"],
            artist: row["artist"],
            finishes: finishes.split(separator: ",").map(String.init),
            images: (try? JSONDecoder().decode([PrintingImage].self, from: Data(images.utf8))) ?? []
        )
    }
}
