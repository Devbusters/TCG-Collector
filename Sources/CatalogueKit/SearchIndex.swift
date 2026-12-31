import Foundation
import GRDB

/// Text prepared for finding parts of it quickly: lowercase, without accents or apostrophes.
public struct SearchText: Sendable, Equatable {
    let bytes: [UInt8]

    public init(_ text: String) {
        let plain = text.utf8.allSatisfy { $0 < 128 } ? text.lowercased()
            : text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        bytes = plain.replacing("’", with: "'").utf8.filter { $0 != UInt8(ascii: "'") }
    }

    var isEmpty: Bool { bytes.isEmpty }

    public func contains(_ other: SearchText) -> Bool {
        if other.isEmpty { return true }
        if isEmpty { return false }
        return bytes.withUnsafeBytes { all in
            other.bytes.withUnsafeBytes { part in
                memmem(all.baseAddress!, all.count, part.baseAddress!, part.count) != nil
            }
        }
    }
}

/// Everything that can be searched, held in memory so filters answer as they're typed.
public final class SearchIndex: Sendable {
    struct Face: Sendable {
        var type: SearchText
        /// Without the reminder text in brackets.
        var text: SearchText
        var fullText: SearchText
        var mana: [String: Int]
        var power, toughness, loyalty, defense: Double?
    }

    struct Card: Sendable {
        var id: String
        var name: SearchText
        /// The name of each face, and all of them together.
        var names: [SearchText]
        var type: SearchText
        var faces: [Face]
        /// One bit for each of W, U, B, R and G. A card that transforms has one for each side.
        var colors: [UInt8]
        var identity: UInt8
        var manaValue: Double
        var keywords: [SearchText]
        var legalities: [String: String]
        /// Lower is more played.
        var popularity: Int
        /// Newest first.
        var printings: [Int] = []
    }

    struct Printing: Sendable {
        var id: String
        var card: Int
        var setCode: String
        var setName: SearchText
        var number: String
        var released: String
        var language: String
        var rarity: Int
        var artist: SearchText
        var flavor: SearchText?
        var finishes: [String]
        /// In cents, by finish and currency, like "foil EUR".
        var prices: [String: Int]
    }

    let cards: [Card]
    let printings: [Printing]
    private let printingsByID: [String: Int]
    /// Cards by the name of each face and by their full name.
    private let cardsByName: [[UInt8]: [Int]]
    let setCodes: Set<String>
    let formats: Set<String>

    static let rarities = ["common", "uncommon", "rare", "special", "mythic", "bonus"]
    private static let colorOrder = ["W", "U", "B", "R", "G"]

    static func mask(_ colors: [String]) -> UInt8 {
        colors.reduce(0) { mask, color in
            colorOrder.firstIndex(of: color).map { mask | 1 << UInt8($0) } ?? mask
        }
    }

    init(_ db: Database) throws {
        let decoder = JSONDecoder()
        func decoded<Value: Decodable>(_ text: String) throws -> Value {
            try decoder.decode(Value.self, from: Data(text.utf8))
        }
        var cards: [Card] = []
        var places: [Int64: Int] = [:]
        // Most cards share these, and reading each again would take most of the time.
        var legalities: [String: [String: String]] = [:]
        let cardRows = try Row.fetchCursor(db, sql: """
            SELECT card.id, card.source_id, card.name, card.popularity, card.facts, card_rules.*
            FROM card JOIN card_rules ON card_rules.card_id = card.id
            """)
        while let row = try cardRows.next() {
            let name: String = row["name"]
            let faces: [CardFace] = try decoded(row["faces"])
            let sides = faces.compactMap(\.colors).map(Self.mask)
            let facts: MagicFacts = try decoded(row["facts"])
            let legal: String = row["legalities"]
            if legalities[legal] == nil { legalities[legal] = try decoded(legal) }
            let keywords: String = row["keywords"]
            let identity: String = row["color_identity"]
            places[row["id"]] = cards.count
            cards.append(Card(
                id: row["source_id"], name: SearchText(name),
                names: ([name] + (faces.count > 1 ? faces.map(\.name) : [])).map(SearchText.init),
                type: SearchText(faces.compactMap(\.type).joined(separator: " // ")),
                faces: faces.map(Self.face), colors: sides.isEmpty ? [Self.mask(facts.colors)] : sides,
                identity: Self.mask(Self.colorOrder.filter { identity.contains($0) }),
                manaValue: row["mana_value"],
                keywords: keywords == "[]" ? [] : (try decoded(keywords) as [String]).map(SearchText.init),
                legalities: legalities[legal]!, popularity: row["popularity"] ?? .max))
        }

        var prices: [Int64: [String: Int]] = [:]
        let priceRows = try Row.fetchCursor(db, sql: "SELECT printing_id, finish, currency, cents FROM price")
        while let row = try priceRows.next() {
            let finish: String = row[1], currency: String = row[2]
            prices[row[0], default: [:]]["\(finish) \(currency)"] = row[3]
        }

        var printings: [Printing] = []
        var byID: [String: Int] = [:]
        var artists: [String: SearchText] = [:]
        var sets: [String: SearchText] = [:]
        var finishLists: [String: [String]] = [:]
        let rows = try Row.fetchCursor(db, sql: """
            SELECT printing.id, printing.source_id, printing.card_id, card_set.code, card_set.name,
                printing.collector_number, printing.released_at, printing.language, printing.rarity,
                printing.artist, printing.finishes, printing.flavor_text
            FROM printing JOIN card_set ON card_set.id = printing.set_id
            ORDER BY printing.released_at DESC, card_set.code, CAST(printing.collector_number AS INTEGER)
            """)
        while let row = try rows.next() {
            guard let card = places[row[2]] else { continue }
            let artist: String = row[9] ?? ""
            if artists[artist] == nil { artists[artist] = SearchText(artist) }
            let set: String = row[4]
            if sets[set] == nil { sets[set] = SearchText(set) }
            let finishes: String = row[10]
            if finishLists[finishes] == nil {
                finishLists[finishes] = finishes.split(separator: ",").map(String.init)
            }
            let flavor: String? = row[11]
            let id: String = row[1]
            byID[id] = printings.count
            cards[card].printings.append(printings.count)
            printings.append(Printing(
                id: id, card: card, setCode: (row[3] as String).lowercased(), setName: sets[set]!,
                number: (row[5] as String).lowercased(), released: row[6], language: row[7],
                rarity: Self.rarities.firstIndex(of: row[8]) ?? 0, artist: artists[artist]!,
                flavor: flavor.map(SearchText.init), finishes: finishLists[finishes]!,
                prices: prices[row[0]] ?? [:]))
        }
        self.cards = cards
        self.printings = printings
        printingsByID = byID
        setCodes = Set(printings.map(\.setCode))
        formats = Set(legalities.values.flatMap(\.keys))
        var byName: [[UInt8]: [Int]] = [:]
        for (index, card) in cards.enumerated() {
            for name in Set(card.names.map(\.bytes)) { byName[name, default: []].append(index) }
        }
        cardsByName = byName
    }

    private static func face(_ face: CardFace) -> Face {
        let text = face.text ?? ""
        let full = SearchText(text)
        return Face(
            type: SearchText(face.type ?? ""),
            text: text.contains("(") ? SearchText(text.replacing(/\ ?\([^)]*\)/, with: "")) : full,
            fullText: full, mana: symbols(face.manaCost ?? ""), power: number(face.power),
            toughness: number(face.toughness), loyalty: number(face.loyalty), defense: number(face.defense))
    }

    /// Counts symbols in "{2}{W}{W}", or in "2ww" as people type it. Plain numbers add up.
    static func symbols(_ cost: String) -> [String: Int] {
        var counts: [String: Int] = [:]
        func add(_ symbol: String) {
            if let number = Int(symbol) { counts["generic", default: 0] += number } else {
                counts[symbol, default: 0] += 1
            }
        }
        var rest = cost.uppercased()[...]
        while let first = rest.first {
            if first == "{", let end = rest.firstIndex(of: "}") {
                add(String(rest[rest.index(after: rest.startIndex)..<end]))
                rest = rest[rest.index(after: end)...]
            } else {
                let digits = rest.prefix { $0.isNumber }
                add(digits.isEmpty ? String(first) : String(digits))
                rest = rest.dropFirst(max(1, digits.count))
            }
        }
        return counts
    }

    /// "*" counts as nothing, so "1+*" is 1.
    private static func number(_ text: String?) -> Double? {
        text.map { Double($0) ?? Double($0.prefix { $0.isNumber || $0 == "-" || $0 == "." }) ?? 0 }
    }

    // MARK: - Looking things up

    func printing(withID id: String) -> Int? { printingsByID[id] }

    /// The source's ID of the card a printing is of.
    public func cardID(ofPrinting id: String) -> String? {
        printingsByID[id].map { cards[printings[$0].card].id }
    }

    /// The card with this name, or with a face of this name. Playable cards win over art cards
    /// and tokens called the same.
    func card(named name: String) -> Int? {
        // Lists also write "Fire/Ice". "SP//dr, Piloted by Peni" is a name as it stands.
        var plain = SearchText(name)
        if cardsByName[plain.bytes] == nil {
            plain = SearchText(name.replacing(/\ *\/\/?\ */, with: " // "))
        }
        let found = cardsByName[plain.bytes] ?? []
        return found.min { a, b in
            func rank(_ index: Int) -> (Int, Int, Int) {
                let card = cards[index]
                return (card.legalities.isEmpty ? 1 : 0, card.name == plain ? 0 : 1, card.popularity)
            }
            return rank(a) < rank(b)
        }
    }
}

/// Builds the index once, the first time it's needed.
actor SearchIndexCache {
    private var building: Task<SearchIndex, Error>?

    func index(from database: DatabaseQueue) async throws -> SearchIndex {
        if let building { return try await building.value }
        let task = Task.detached { try await database.read { try SearchIndex($0) } }
        building = task
        do { return try await task.value } catch {
            building = nil
            throw error
        }
    }
}

extension Catalogue {
    /// For searching with filters. Making it takes a moment the first time.
    public func searchIndex() async throws -> SearchIndex { try await indexCache.index(from: database) }
}
