import Foundation
import GRDB

/// What a list from somewhere else says about a card.
public struct PrintingQuery: Sendable, Equatable {
    public var id: String
    public var name: String
    /// The set's code, name or both.
    public var sets: [String]
    public var collectorNumber: String
    /// Decides between printings that only differ in this. Nil if it isn't known.
    public var language: String?

    public init(
        id: String = "", name: String = "", sets: [String] = [], collectorNumber: String = "",
        language: String? = nil
    ) {
        self.id = id
        self.name = name
        self.sets = sets
        self.collectorNumber = collectorNumber
        self.language = language
    }
}

public enum PrintingMatch: Sendable, Equatable {
    case found(Printing)
    /// The set has this number, but it's a different card.
    case otherCard(Printing)
    /// The set has this many versions of the card, and nothing says which.
    case several(Int)
    case unknownSet
    case notInSet
    case notEnoughDetails
}

extension Catalogue {
    /// Finds the one printing each query means: by ID, then by set and number, then by set and
    /// name. Never guesses between several. Gives the results in the order asked.
    public func match(_ queries: [PrintingQuery]) async throws -> [PrintingMatch] {
        try await database.read { db in
            var setIDs: [String: Int64] = [:]
            for row in try Row.fetchAll(db, sql: "SELECT id, code, name FROM card_set ORDER BY released_at DESC") {
                setIDs[Self.plain(row["name"])] = row["id"]
            }
            // Codes last, so they win over a set whose name looks like one.
            for row in try Row.fetchAll(db, sql: "SELECT id, code FROM card_set") {
                setIDs[Self.plain(row["code"])] = row["id"]
            }
            var names = SetNames()
            return try queries.map { try Self.match($0, setIDs: setIDs, names: &names, in: db) }
        }
    }

    private static func match(
        _ query: PrintingQuery, setIDs: [String: Int64], names: inout SetNames, in db: Database
    ) throws -> PrintingMatch {
        if !query.id.isEmpty, let row = try Row.fetchOne(db.cachedStatement(sql: """
            \(columns)
            FROM printing
            JOIN card_set ON card_set.id = printing.set_id
            JOIN card ON card.id = printing.card_id
            WHERE printing.source = '\(CatalogueImporter.source)' AND printing.source_id = ?
            """), arguments: [query.id]) {
            return .found(printing(row))
        }
        guard !query.sets.isEmpty, !query.collectorNumber.isEmpty || !query.name.isEmpty
        else { return .notEnoughDetails }
        guard let setID = query.sets.lazy.compactMap({ setIDs[plain($0)] }).first
        else { return .unknownSet }

        if !query.collectorNumber.isEmpty {
            // Some lists pad the number, as in "0161".
            let unpadded = String(query.collectorNumber.drop { $0 == "0" })
            let numbered = try printings(
                inSet: setID, where: "printing.collector_number IN (?, ?)",
                [query.collectorNumber, unpadded.isEmpty ? query.collectorNumber : unpadded], in: db)
            if !numbered.isEmpty {
                let named = numbered.filter { query.name.isEmpty || front(query.name) == front($0.name) }
                return named.isEmpty ? .otherCard(numbered[0]) : only(named, for: query)
            }
            if query.name.isEmpty { return .notInSet }
        }
        // A number that isn't in the set is ignored, because sites number some cards differently.
        let named = try names.printings(called: front(query.name), inSet: setID, in: db).flatMap {
            try printings(inSet: setID, where: "printing.source_id = ?", [$0], in: db)
        }
        return named.isEmpty ? .notInSet : only(named, for: query)
    }

    private static func only(_ printings: [Printing], for query: PrintingQuery) -> PrintingMatch {
        if printings.count == 1 { return .found(printings[0]) }
        let sameLanguage = printings.filter { $0.language == query.language ?? "en" }
        return sameLanguage.count == 1 ? .found(sameLanguage[0]) : .several(printings.count)
    }

    private static func printings(
        inSet setID: Int64, where condition: String, _ values: [String], in db: Database
    ) throws -> [Printing] {
        try Row.fetchAll(db.cachedStatement(sql: """
            \(columns)
            FROM printing
            JOIN card_set ON card_set.id = printing.set_id
            JOIN card ON card.id = printing.card_id
            WHERE printing.set_id = ? AND \(condition)
            """), arguments: [setID] + StatementArguments(values)).map(printing)
    }

    /// The names in each set, read once per set because a list can have thousands of lines.
    private struct SetNames {
        private var sets: [Int64: [String: [String]]] = [:]

        /// The source's IDs of the printings with this name, as `front` gives it.
        mutating func printings(called name: String, inSet setID: Int64, in db: Database) throws -> [String] {
            if let known = sets[setID] { return known[name] ?? [] }
            let rows = try Row.fetchAll(db, sql: """
                SELECT card.name, printing.source_id FROM printing
                JOIN card ON card.id = printing.card_id WHERE printing.set_id = ?
                """, arguments: [setID])
            let names = Dictionary(grouping: rows) { front($0["name"]) }
                .mapValues { $0.map { $0["source_id"] as String } }
            sets[setID] = names
            return names[name] ?? []
        }
    }

    /// The front face's name, because lists often leave out the other one.
    private static func front(_ name: String) -> String {
        plain(name.components(separatedBy: "//")[0])
    }

    /// Ignores capitals, accents, spaces and punctuation.
    private static func plain(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .filter { $0.isLetter || $0.isNumber }
    }
}
