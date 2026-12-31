import Foundation

public enum ImportError: LocalizedError, Equatable {
    case notACardList
    case empty

    public var errorDescription: String? {
        switch self {
        case .notACardList:
            "This doesn't look like a list of cards. It has to be a CSV file whose first line names the columns, with at least a card name or a Scryfall ID."
        case .empty:
            "There are no cards in this file."
        }
    }
}

/// A card list exported from another app, or from this one, with its values translated into the
/// ones this app uses. It hasn't been compared with the catalogue yet.
public struct ImportFile: Sendable, Equatable {
    /// One line of the file.
    public struct Line: Sendable, Equatable {
        /// Where it is in the file, counting from 1.
        public var number: Int
        public var name = ""
        /// The set's code, name or both, whichever the file has.
        public var sets: [String] = []
        public var collectorNumber = ""
        public var sourceID = ""
        public var quantity = 1
        /// Nil if the file doesn't say. The same goes for the values below.
        public var finish: String?
        public var condition: String?
        public var language: String?
        public var paidCents: Int?
        public var paidCurrency: String?
        public var addedAt: Date?
        public var notes = ""
        /// The binder or box. Empty if the file doesn't say.
        public var place = ""
    }

    /// A line that can't be imported.
    public struct Problem: Sendable, Equatable, Identifiable {
        public var line: Int
        public var name: String
        public var reason: String
        public var id: Int { line }

        public init(line: Int, name: String, reason: String) {
            self.line = line
            self.name = name
            self.reason = reason
        }
    }

    /// The app that made the file, if its columns give it away.
    public private(set) var origin: String?
    public private(set) var lines: [Line] = []
    public private(set) var problems: [Problem] = []
    /// How values were translated or left out, and for how many lines.
    public private(set) var notes: [String: Int] = [:]

    public init(_ data: Data, game: Game) throws {
        var rows = CSVReader.rows(data)
        guard !rows.isEmpty else { throw ImportError.empty }
        let columns = Columns(rows.removeFirst().values)
        guard columns.has(.name) || columns.has(.sourceID) else { throw ImportError.notACardList }
        guard !rows.isEmpty else { throw ImportError.empty }

        origin = columns.origin
        let areAmerican = columns.origin == "Moxfield"
            || Conditions.areAmerican(Set(rows.map { columns.value(.condition, in: $0.values) }))
        lines.reserveCapacity(rows.count)
        for row in rows {
            switch read(row, columns, game: game, areAmerican: areAmerican) {
            case .success(let line): lines.append(line)
            case .failure(let problem):
                let name = columns.value(.name, in: row.values)
                problems.append(Problem(line: row.line, name: name, reason: problem.reason))
            }
        }
    }

    private struct Unreadable: Error { var reason: String }

    private mutating func read(
        _ row: CSVReader.Row, _ columns: Columns, game: Game, areAmerican: Bool
    ) -> Result<Line, Unreadable> {
        func value(_ column: Column) -> String { columns.value(column, in: row.values) }
        func isTrue(_ column: Column) -> Bool { ["true", "yes", "1"].contains(value(column).lowercased()) }

        let itsGame = value(.game).lowercased()
        guard itsGame.isEmpty || itsGame == game.id || itsGame.hasPrefix("magic") else {
            return .failure(Unreadable(reason: "It's from another game, \(value(.game))."))
        }
        guard !isTrue(.proxy) else { return .failure(Unreadable(reason: "It's a proxy.")) }

        var line = Line(number: row.line)
        line.name = value(.name)
        line.sets = [value(.setCode), value(.setName)].filter { !$0.isEmpty }
        line.collectorNumber = value(.collectorNumber)
        line.sourceID = value(.sourceID).lowercased()

        let quantity = value(.quantity)
        if !quantity.isEmpty {
            guard let number = Int(quantity), (1...100_000).contains(number) else {
                return .failure(Unreadable(reason: "Its quantity is “\(quantity)”."))
            }
            line.quantity = number
        }

        switch value(.finish).lowercased() {
        case "": break
        case "normal", "nonfoil", "non-foil", "false", "no", "regular": line.finish = "nonfoil"
        case "foil", "true", "yes": line.finish = "foil"
        case "etched", "etched foil", "foil etched": line.finish = "etched"
        default:
            return .failure(Unreadable(reason: "Its finish, “\(value(.finish))”, isn't one this app knows."))
        }

        let condition = value(.condition)
        if !condition.isEmpty {
            if let known = Conditions.read(condition, game: game, areAmerican: areAmerican) {
                line.condition = known.id
                if known.isTranslated {
                    note("Condition “\(condition)” becomes \(game.name(ofCondition: known.id))")
                }
            } else {
                note("Condition “\(condition)” isn't one this app knows, so it becomes Near Mint")
            }
        }

        let language = value(.language)
        if !language.isEmpty {
            line.language = Languages.id(language, game: game)
            if line.language == nil {
                note("Language “\(language)” isn't one this app knows, so the printing's own is used")
            }
        }

        readPrice(value(.price), currency: value(.currency), keepsZero: columns.isOurs, into: &line)

        let date = value(.addedAt)
        if !date.isEmpty {
            line.addedAt = Self.date(date)
            if line.addedAt == nil { note("The date added can't be read, so today's is used") }
        }

        line.place = value(.place)
        let marks = [(Column.misprint, "Misprint"), (.altered, "Altered"), (.signed, "Signed")]
            .filter { isTrue($0.0) }.map(\.1).joined(separator: ", ")
        line.notes = [marks, value(.notes)].filter { !$0.isEmpty }.joined(separator: "\n")
        return .success(line)
    }

    private mutating func readPrice(
        _ text: String, currency: String, keepsZero: Bool, into line: inout Line
    ) {
        guard !text.isEmpty else { return }
        guard let cents = Self.cents(text) else {
            return note("Price paid “\(text)” can't be read, so it's left out")
        }
        // Other apps write zero when no price was given.
        guard cents > 0 || keepsZero else { return note("A price paid of zero is left out") }
        let currency = !currency.isEmpty ? currency.uppercased()
            : text.contains("€") ? "EUR" : text.contains("$") ? "USD" : nil
        guard currency == nil || ["EUR", "USD"].contains(currency) else {
            return note("Prices paid in \(currency!) are left out, because the app has only euros and US dollars")
        }
        line.paidCents = cents
        line.paidCurrency = currency
    }

    private mutating func note(_ text: String) { notes[text, default: 0] += 1 }

    /// Reads "19.45", "19,45", "$1,234.50" and "1.234,50 €". Nil if it isn't clearly an amount.
    static func cents(_ text: String) -> Int? {
        var text = text.filter { !$0.isWhitespace && $0 != "€" && $0 != "$" }
        if let comma = text.lastIndex(of: ",") {
            if let point = text.lastIndex(of: "."), point > comma {
                text.removeAll { $0 == "," }
            } else {
                text = text.replacing(".", with: "").replacing(",", with: ".")
            }
        }
        guard text.wholeMatch(of: /\d{1,8}(\.\d*)?/) != nil,
              let amount = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX"))
        else { return nil }
        return Int((NSDecimalNumber(decimal: amount * 100).doubleValue).rounded())
    }

    private static let plainDate = Date.ISO8601FormatStyle()
    private static let exactDate = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    private static let dayOnly = Date.ISO8601FormatStyle(timeZone: .current).year().month().day()

    static func date(_ text: String) -> Date? {
        if text.count == 10 { return try? dayOnly.parse(text) }
        return (try? exactDate.parse(text)) ?? (try? plainDate.parse(text))
    }
}

// MARK: - Columns

private enum Column: CaseIterable {
    case quantity, name, setCode, setName, collectorNumber, sourceID, finish, condition, language
    case price, currency, addedAt, notes, place, game, misprint, altered, signed, proxy

    /// What apps call it, without spaces or capitals. The first one a file has is used.
    var names: [String] {
        switch self {
        case .quantity: ["quantity", "count", "qty", "amount"]
        case .name: ["name", "cardname", "card"]
        case .setCode: ["setcode", "editioncode", "edition", "set", "expansioncode"]
        case .setName: ["setname", "editionname", "expansion"]
        case .collectorNumber: ["collectornumber", "cardnumber", "number"]
        case .sourceID: ["scryfallid", "sourceid"]
        case .finish: ["finish", "foil", "printing"]
        case .condition: ["condition"]
        case .language: ["language", "lang"]
        case .price: ["purchaseprice", "pricepaid", "pricebought"]
        case .currency: ["purchasepricecurrency", "currency"]
        case .addedAt: ["dateadded", "added"]
        case .notes: ["notes", "note", "comment", "comments"]
        case .place: ["location", "bindername", "binder", "place", "storage"]
        case .game: ["game"]
        case .misprint: ["misprint"]
        case .altered: ["altered", "alter"]
        case .signed: ["signed"]
        case .proxy: ["proxy"]
        }
    }
}

private struct Columns {
    private var places: [Column: Int] = [:]
    let origin: String?
    var isOurs: Bool { origin == "TCG Collector" }

    init(_ header: [String]) {
        let names = header.map { $0.lowercased().filter { $0.isLetter || $0.isNumber } }
        for column in Column.allCases {
            places[column] = column.names.lazy.compactMap { names.firstIndex(of: $0) }.first
        }
        origin = names.contains("manaboxid") ? "ManaBox"
            : names.contains("tradelistcount") && names.contains("lastmodified") ? "Moxfield"
            : names.contains("sourceid") ? "TCG Collector" : nil
    }

    func has(_ column: Column) -> Bool { places[column] != nil }

    /// Empty if the file doesn't have the column, or the row stops short of it.
    func value(_ column: Column, in values: [String]) -> String {
        guard let place = places[column], place < values.count else { return "" }
        return values[place].trimmingCharacters(in: .whitespaces)
    }
}

// MARK: - Conditions and languages

private enum Conditions {
    private static func plain(_ text: String) -> String { text.lowercased().filter(\.isLetter) }

    /// "LP" and "Played" mean different things on the American and European scales, so this goes
    /// by the other conditions in the file.
    static func areAmerican(_ texts: Set<String>) -> Bool {
        let texts = Set(texts.map(plain))
        let european: Set = ["ex", "gd", "pl", "po", "excellent", "good", "lightplayed", "poor"]
        return texts.isDisjoint(with: european)
            && (texts.contains("lp") || texts.contains { american($0) != nil })
    }

    /// The nearest condition on Cardmarket's scale to one only used in America.
    private static func american(_ plain: String) -> String? {
        switch plain {
        case "sp", "lightlyplayed", "slightlyplayed", "goodlightlyplayed": "EX"
        case "mp", "moderatelyplayed": "GD"
        case "hp", "heavilyplayed": "PL"
        case "d", "dmg", "damaged": "PO"
        default: nil
        }
    }

    /// - Returns: the condition, and whether it had to be moved from the American scale.
    static func read(
        _ text: String, game: Game, areAmerican: Bool
    ) -> (id: String, isTranslated: Bool)? {
        let text = plain(text)
        if let id = american(text) { return (id, true) }
        if areAmerican, text == "lp" { return ("EX", true) }
        if areAmerican, text == "played" { return ("GD", true) }
        if text == "m" { return ("MT", false) }
        return game.conditions.first { plain($0.id) == text || plain($0.name) == text }
            .map { ($0.id, false) }
    }
}

private enum Languages {
    static func id(_ text: String, game: Game) -> String? {
        let text = text.lowercased().replacing("_", with: "-")
        if let id = game.languages.first(where: { $0.id == text || $0.name.lowercased() == text })?.id {
            return id
        }
        return switch text {
        case "jp": "ja"
        case "kr": "ko"
        case "sp": "es"
        case "pt-br", "portuguese (brazil)": "pt"
        case "zh", "zh-cn", "zh-hans", "cs", "chinese simplified": "zhs"
        case "zh-tw", "zh-hant", "ct", "chinese traditional": "zht"
        default: nil
        }
    }
}
