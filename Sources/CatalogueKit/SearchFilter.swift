import Foundation
import GRDB

/// Copies of a card in someone's collection, so a search can ask about them too.
public struct SearchCopy: Sendable {
    public var finish: String
    public var condition: String
    public var language: String
    public var quantity: Int
    /// In cents, by currency.
    public var paid: [String: Int]
    public var place: String
    public var notes: String
    /// Everything a plain word is looked for in.
    public var words: SearchText

    public init(
        finish: String, condition: String, language: String, quantity: Int, paid: [String: Int],
        place: String, notes: String, words: SearchText
    ) {
        self.finish = finish
        self.condition = condition
        self.language = language
        self.quantity = quantity
        self.paid = paid
        self.place = place
        self.notes = notes
        self.words = words
    }
}

/// A typed search, ready to check printings against.
public struct SearchFilter: Sendable {
    struct Candidate {
        let index: SearchIndex
        let number: Int
        let copy: SearchCopy?
        let isOwned: Bool
        var printing: SearchIndex.Printing { index.printings[number] }
        var card: SearchIndex.Card { index.cards[index.printings[number].card] }
    }

    typealias Check = @Sendable (Candidate) -> Bool

    /// What isn't understood, in words to show. Those parts are left out of the search.
    public private(set) var problems: [String] = []
    /// Whether every printing of a card is wanted, rather than one for each card.
    public private(set) var wantsEveryPrinting = false
    /// Whether it asks which cards are owned.
    private(set) var asksOwned = false
    /// Nil if there's nothing to look for.
    private var check: Check?
    private let index: SearchIndex

    public var isEmpty: Bool { check == nil }

    /// - Parameter inCollection: whether it's for copies someone owns, which have more to ask about.
    public init(_ query: SearchQuery, index: SearchIndex, inCollection: Bool) {
        self.index = index
        check = query.root.flatMap { build($0, inCollection: inCollection) }
    }

    public func matches(printing id: String, copy: SearchCopy) -> Bool {
        guard let check, let number = index.printing(withID: id) else { return false }
        return check(Candidate(index: index, number: number, copy: copy, isOwned: true))
    }

    func matches(_ number: Int, owned: Set<Int>) -> Bool {
        check?(Candidate(index: index, number: number, copy: nil, isOwned: owned.contains(number))) ?? false
    }

    // MARK: - Building

    private static let keys: [String: [String]] = [
        "name": ["name", "n"], "text": ["o", "oracle", "text"], "fulltext": ["fo", "fulloracle"],
        "type": ["t", "type"], "keyword": ["kw", "keyword"], "flavor": ["ft", "flavor", "flavour"],
        "artist": ["a", "artist"], "color": ["c", "color", "colors", "colour"],
        "identity": ["id", "identity", "ci"], "mana": ["m", "mana"],
        "manavalue": ["mv", "cmc", "manavalue"], "power": ["pow", "power"],
        "toughness": ["tou", "toughness"], "loyalty": ["loy", "loyalty"], "defense": ["def", "defense"],
        "rarity": ["r", "rarity"], "set": ["s", "set", "e", "edition"], "number": ["cn", "number"],
        "format": ["f", "format", "legal"], "banned": ["banned"], "restricted": ["restricted"],
        "year": ["year"], "date": ["date"], "eur": ["eur"], "usd": ["usd"],
        "language": ["lang", "language", "l"], "is": ["is"], "not": ["not"], "unique": ["unique"],
        "place": ["place", "location", "binder", "box"], "condition": ["cond", "condition"], "paid": ["paid"],
        "quantity": ["qty", "quantity"], "note": ["note", "notes"],
    ]
    private static let kinds = Dictionary(uniqueKeysWithValues: keys.flatMap { kind, names in names.map { ($0, kind) } })
    private static let collectionOnly: Set = ["place", "condition", "paid", "quantity", "note", "language"]

    static func isKnown(_ key: String) -> Bool { kinds[key] != nil }

    private mutating func build(_ node: SearchQuery.Node, inCollection: Bool) -> Check? {
        switch node {
        case .word(let word):
            let part = SearchText(word)
            return { ($0.copy?.words ?? $0.card.name).contains(part) }
        case .exactName(let name):
            let whole = SearchText(name)
            return { $0.card.names.contains(whole) }
        case .not(let node):
            guard let check = build(node, inCollection: inCollection) else { return nil }
            return { !check($0) }
        case .all(let nodes):
            let checks = nodes.compactMap { build($0, inCollection: inCollection) }
            if checks.isEmpty { return nil }
            return { candidate in checks.allSatisfy { $0(candidate) } }
        case .any(let nodes):
            let checks = nodes.compactMap { build($0, inCollection: inCollection) }
            if checks.isEmpty { return nil }
            return { candidate in checks.contains { $0(candidate) } }
        case .term(let term):
            guard let kind = Self.kinds[term.key] else {
                problems.append("“\(term.key)” isn't a filter this app knows.")
                return nil
            }
            if kind == "unique" {
                wantsEveryPrinting = ["prints", "printings"].contains(term.value.lowercased())
                return nil
            }
            guard inCollection || !Self.collectionOnly.contains(kind) else {
                problems.append("“\(term.key)” only works in your collection.")
                return nil
            }
            guard let check = check(kind, term) else {
                problems.append("“\(term.text)” isn't understood.")
                return nil
            }
            return check
        }
    }

    private mutating func check(_ kind: String, _ term: SearchQuery.Term) -> Check? {
        let value = term.value.lowercased()
        let part = SearchText(term.value)
        let comparison = term.comparison
        /// For filters where only "is" and "isn't" make sense.
        func plain(_ check: @escaping Check) -> Check? {
            switch comparison {
            case .matches, .equal: check
            case .notEqual: { !check($0) }
            default: nil
            }
        }
        func number(_ read: @escaping @Sendable (Candidate) -> [Double]) -> Check? {
            guard let wanted = Double(value.replacing(",", with: ".")) else { return nil }
            return { candidate in read(candidate).contains { Self.compare($0, comparison, wanted) } }
        }

        switch kind {
        case "name": return plain { $0.card.name.contains(part) }
        case "text", "fulltext":
            let isFull = kind == "fulltext"
            // "~" stands for the card's own name.
            guard term.value.contains("~") else {
                return plain { $0.card.faces.contains { (isFull ? $0.fullText : $0.text).contains(part) } }
            }
            let pieces = term.value
            // Newer wordings say "this creature" instead.
            let others = ["creature", "artifact", "enchantment", "land", "aura", "equipment", "vehicle", "card", "spell"]
                .map { SearchText(pieces.replacing("~", with: "this \($0)")) }
            return plain { candidate in
                if candidate.card.faces.contains(where: { face in others.contains { face.text.contains($0) } }) {
                    return true
                }
                return candidate.card.names.contains { name in
                    let name = String(decoding: name.bytes, as: UTF8.self)
                    // Legends often go by the part before the comma.
                    return Set([name, String(name.prefix { $0 != "," })]).contains { name in
                        let part = SearchText(pieces.replacing("~", with: name))
                        return candidate.card.faces.contains { $0.text.contains(part) }
                    }
                }
            }
        case "type": return plain { $0.card.type.contains(part) }
        case "keyword": return plain { $0.card.keywords.contains(part) }
        case "flavor": return plain { $0.printing.flavor?.contains(part) ?? false }
        case "artist": return plain { $0.printing.artist.contains(part) }
        case "note": return plain { SearchText($0.copy?.notes ?? "").contains(part) }
        case "place":
            if value == "none" { return plain { $0.copy?.place.isEmpty ?? false } }
            return plain { SearchText($0.copy?.place ?? "").contains(part) }
        case "condition": return plain { $0.copy?.condition.lowercased() == value }
        case "language":
            let codes = ["english": "en", "portuguese": "pt", "spanish": "es", "french": "fr", "german": "de",
                         "italian": "it", "japanese": "ja", "korean": "ko", "russian": "ru"]
            let code = codes[value] ?? value
            return plain { $0.copy?.language ?? $0.printing.language == code }
        case "color", "identity": return color(value, comparison, isIdentity: kind == "identity")
        case "mana":
            let wanted = SearchIndex.symbols(term.value)
            @Sendable func covers(_ a: [String: Int], _ b: [String: Int]) -> Bool { b.allSatisfy { a[$0.key, default: 0] >= $0.value } }
            return { candidate in
                candidate.card.faces.contains { face in
                    guard !face.mana.isEmpty else { return false }
                    return switch comparison {
                    case .matches, .atLeast: covers(face.mana, wanted)
                    case .equal: face.mana == wanted
                    case .notEqual: face.mana != wanted
                    case .atMost: covers(wanted, face.mana)
                    case .less: covers(wanted, face.mana) && face.mana != wanted
                    case .more: covers(face.mana, wanted) && face.mana != wanted
                    }
                }
            }
        case "manavalue":
            if value == "even" { return plain { $0.card.manaValue.truncatingRemainder(dividingBy: 2) == 0 } }
            if value == "odd" { return plain { $0.card.manaValue.truncatingRemainder(dividingBy: 2) == 1 } }
            return number { [$0.card.manaValue] }
        case "power", "toughness", "loyalty", "defense":
            func stat(_ kind: String) -> (@Sendable (SearchIndex.Face) -> Double?)? {
                switch Self.kinds[kind] {
                case "power": { $0.power }
                case "toughness": { $0.toughness }
                case "loyalty": { $0.loyalty }
                case "defense": { $0.defense }
                default: nil
                }
            }
            let left = stat(kind)!
            // As in pow>tou.
            if let right = stat(value) {
                return { candidate in
                    candidate.card.faces.contains { face in
                        guard let a = left(face), let b = right(face) else { return false }
                        return Self.compare(a, comparison, b)
                    }
                }
            }
            return number { $0.card.faces.compactMap(left) }
        case "rarity":
            let names = ["c": "common", "u": "uncommon", "r": "rare", "m": "mythic", "s": "special", "b": "bonus"]
            guard let wanted = SearchIndex.rarities.firstIndex(of: names[value] ?? value) else { return nil }
            return { Self.compare(Double($0.printing.rarity), comparison, Double(wanted)) }
        case "set":
            if index.setCodes.contains(value) { return plain { $0.printing.setCode == value } }
            return plain { $0.printing.setName.contains(part) }
        case "number":
            if comparison == .matches || comparison == .equal || comparison == .notEqual {
                return plain { $0.printing.number == value }
            }
            return number { [Double($0.printing.number.prefix { $0.isNumber })].compactMap { $0 } }
        case "format", "banned", "restricted":
            let aliases = ["edh": "commander", "cmdr": "commander", "pdh": "paupercommander"]
            let format = aliases[value] ?? value
            guard index.formats.contains(format) else { return nil }
            return plain { candidate in
                let status = candidate.card.legalities[format]
                return kind == "format" ? status == "legal" || status == "restricted" : status == kind
            }
        case "year": return number { [Double($0.printing.released.prefix(4))].compactMap { $0 } }
        case "date":
            guard value.wholeMatch(of: /\d{4}-\d\d-\d\d/) != nil else { return nil }
            @Sendable func days(_ date: String) -> Double { Double(date.replacing("-", with: "")) ?? 0 }
            let wanted = days(value)
            return { Self.compare(days($0.printing.released), comparison, wanted) }
        case "eur", "usd":
            let currency = kind.uppercased()
            return number { candidate in
                let prices = candidate.printing.prices
                let finishes = candidate.copy.map { [$0.finish] } ?? ["nonfoil", "foil", "etched"]
                return finishes.lazy.compactMap { prices["\($0) \(currency)"] }.first.map { [Double($0) / 100] } ?? []
            }
        case "paid": return number { ($0.copy?.paid.values).map { $0.map { Double($0) / 100 } } ?? [] }
        case "quantity": return number { [Double($0.copy?.quantity ?? 0)] }
        case "is", "not":
            guard comparison == .matches || comparison == .equal, let check = quality(value) else { return nil }
            return kind == "is" ? check : { !check($0) }
        default: return nil
        }
    }

    private static func compare(_ a: Double, _ comparison: SearchQuery.Comparison, _ b: Double) -> Bool {
        switch comparison {
        case .matches, .equal: a == b
        case .notEqual: a != b
        case .less: a < b
        case .atMost: a <= b
        case .more: a > b
        case .atLeast: a >= b
        }
    }

    private static let colorNames: [String: String] = [
        "white": "w", "blue": "u", "black": "b", "red": "r", "green": "g",
        "azorius": "wu", "dimir": "ub", "rakdos": "br", "gruul": "rg", "selesnya": "gw",
        "orzhov": "wb", "izzet": "ur", "golgari": "bg", "boros": "rw", "simic": "gu",
        "silverquill": "wb", "prismari": "ur", "witherbloom": "bg", "lorehold": "rw", "quandrix": "gu",
        "bant": "gwu", "esper": "wub", "grixis": "ubr", "jund": "brg", "naya": "rgw",
        "abzan": "wbg", "jeskai": "urw", "sultai": "bgu", "mardu": "rwb", "temur": "gur",
        "chaos": "ubrg", "aggression": "brgw", "altruism": "rgwu", "growth": "gwub", "artifice": "wubr",
        "colorless": "", "colourless": "", "c": "",
    ]

    private func color(
        _ value: String, _ comparison: SearchQuery.Comparison, isIdentity: Bool
    ) -> Check? {
        let read: @Sendable (Candidate) -> [UInt8] = { isIdentity ? [$0.card.identity] : $0.card.colors }
        if ["m", "multi", "multicolor", "multicolour"].contains(value) {
            guard comparison == .matches || comparison == .equal else { return nil }
            return { read($0).contains { $0.nonzeroBitCount > 1 } }
        }
        if let count = Double(value) {
            return { read($0).contains { Self.compare(Double($0.nonzeroBitCount), comparison, count) } }
        }
        let letters = Self.colorNames[value] ?? value
        guard letters.allSatisfy({ "wubrg".contains($0) }) else { return nil }
        let wanted = SearchIndex.mask(letters.uppercased().map(String.init))
        let matches: @Sendable (UInt8) -> Bool = { has in
            let hasAll = has & wanted == wanted, hasOnly = has & ~wanted == 0
            return switch comparison {
            // Scryfall reads c:wu as "at least these" but id:wu as "fits in a deck of these".
            case .matches: isIdentity ? hasOnly : wanted == 0 ? has == 0 : hasAll
            case .equal: has == wanted
            case .notEqual: has != wanted
            case .atLeast: hasAll
            case .atMost: hasOnly
            case .more: hasAll && has != wanted
            case .less: hasOnly && has != wanted
            }
        }
        return { read($0).contains(where: matches) }
    }

    private mutating func quality(_ value: String) -> Check? {
        func type(_ names: String...) -> Check {
            let parts = names.map(SearchText.init)
            return { candidate in parts.contains { candidate.card.type.contains($0) } }
        }
        let isPermanent = type("artifact", "battle", "creature", "enchantment", "land", "planeswalker")
        switch value {
        case "foil", "nonfoil", "etched":
            return { $0.copy.map { $0.finish == value } ?? $0.printing.finishes.contains(value) }
        case "owned":
            asksOwned = true
            return { $0.isOwned }
        case "permanent": return isPermanent
        case "spell":
            let land = SearchText("land")
            return { !$0.card.legalities.isEmpty && $0.card.faces.contains { !$0.type.contains(land) } }
        case "historic": return type("artifact", "legendary", "saga")
        case "vanilla":
            let creature = SearchText("creature")
            return { $0.card.faces.contains { $0.fullText.isEmpty && $0.type.contains(creature) } }
        case "hybrid": return { $0.card.faces.contains { $0.mana.keys.contains { $0.contains("/") && !$0.contains("/P") } } }
        case "phyrexian": return { $0.card.faces.contains { $0.mana.keys.contains { $0.contains("/P") } } }
        case "multicolor", "multicolour": return { $0.card.colors.contains { $0.nonzeroBitCount > 1 } }
        case "reprint": return { $0.card.printings.last != $0.number }
        case "firstprint": return { $0.card.printings.last == $0.number }
        case "commander":
            let words = SearchText("can be your commander")
            let legendary = SearchText("legendary"), creature = SearchText("creature")
            let crewed = ["vehicle", "spacecraft"].map(SearchText.init)
            return { candidate in
                let card = candidate.card, front = card.faces[0]
                guard card.legalities["commander"] == "legal" else { return false }
                return card.faces.contains { $0.fullText.contains(words) }
                    || front.type.contains(legendary) && (front.type.contains(creature)
                        || front.power != nil && crewed.contains(where: front.type.contains))
            }
        default: return nil
        }
    }
}

extension Catalogue {
    /// Finds cards by a name, a set and number, or filters in Scryfall's style.
    /// - Parameters:
    ///   - owned: the source's IDs of the printings in the collection.
    ///   - limit: the most to give back when filters are used.
    @concurrent
    public func find(
        _ text: String, inSet setCode: String? = nil, owned: [String] = [], limit: Int = 1000
    ) async throws -> SearchResults {
        let query = SearchQuery(text)
        guard !query.isPlain else { return try await search(text, inSet: setCode) }
        let index = try await searchIndex()
        let filter = SearchFilter(query, index: index, inCollection: false)
        guard !filter.isEmpty else {
            // Nothing to go on yet, so show what would be there without the filter.
            var results = filter.problems.isEmpty ? try await search("", inSet: setCode) : SearchResults()
            results.problems = filter.problems
            return results
        }
        let set = setCode?.lowercased()
        // In a locked set the exact printing matters, so all of them are listed.
        let everyPrinting = filter.wantsEveryPrinting || set != nil
        let ownedNumbers = Set(owned.compactMap(index.printing))
        // Listing cards, any printing of one makes it owned.
        let countedAsOwned = everyPrinting || !filter.asksOwned ? ownedNumbers
            : Set(ownedNumbers.flatMap { index.cards[index.printings[$0].card].printings })
        let today = Date.now.formatted(.iso8601.year().month().day())
        var found: [(card: Int, printings: [Int])] = []
        for (number, card) in index.cards.enumerated() {
            let printings = card.printings.filter {
                (set == nil || index.printings[$0].setCode == set) && filter.matches($0, owned: countedAsOwned)
            }
            guard !printings.isEmpty else { continue }
            let best = (filter.asksOwned ? printings.first(where: ownedNumbers.contains) : nil)
                ?? printings.first { index.printings[$0].released <= today } ?? printings[0]
            found.append((number, everyPrinting ? printings : [best]))
            if number.isMultiple(of: 5000) { try Task.checkCancellation() }
        }
        try Task.checkCancellation()
        found.sort {
            let (a, b) = (index.cards[$0.card], index.cards[$1.card])
            return a.popularity == b.popularity
                ? a.name.bytes.lexicographicallyPrecedes(b.name.bytes) : a.popularity < b.popularity
        }
        var numbers = found.flatMap(\.printings)
        let total = numbers.count
        numbers = Array(numbers.prefix(limit))
        let printings = try await printings(withIDs: numbers.map { index.printings[$0].id })
        // Only one result leaves no doubt about which card is meant.
        return SearchResults(
            printings: printings, firstIsMatch: total == 1, total: total, problems: filter.problems)
    }

    /// In the order asked.
    public func printings(withIDs ids: [String]) async throws -> [Printing] {
        let list = String(decoding: try JSONEncoder().encode(ids), as: UTF8.self)
        let found = try await database.read { db in
            try Row.fetchAll(db, sql: """
                \(Self.columns)
                FROM json_each(?) AS wanted
                JOIN printing ON printing.source = '\(CatalogueImporter.source)'
                    AND printing.source_id = wanted.value
                JOIN card_set ON card_set.id = printing.set_id
                JOIN card ON card.id = printing.card_id
                """, arguments: [list]).map(Self.printing)
        }
        let byID = Dictionary(found.map { ($0.id, $0) }) { (first: Printing, _) in first }
        return ids.compactMap { byID[$0] }
    }
}
