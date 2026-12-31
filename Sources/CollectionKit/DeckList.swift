import Foundation

/// A deck as text, the way MTG Arena, Moxfield, ManaBox and most deck sites write it.
public struct DeckList: Sendable, Equatable {
    public struct Line: Sendable, Equatable {
        /// Where it is in the text, counting from 1.
        public var number: Int
        public var quantity: Int
        public var name: String
        public var setCode: String?
        public var collectorNumber: String?
        public var board: Deck.Board
    }

    public private(set) var name: String?
    public private(set) var lines: [Line] = []
    /// Lines that aren't cards, as they are in the text.
    public private(set) var unread: [String] = []

    private static let headings: [String: Deck.Board] = [
        "commander": .commander, "commanders": .commander, "companion": .side,
        "deck": .main, "main": .main, "maindeck": .main, "mainboard": .main, "main deck": .main,
        "sideboard": .side, "side": .side, "maybeboard": .maybe, "considering": .maybe, "maybe": .maybe,
        // Some sites group the deck by type.
        "creatures": .main, "creature": .main, "lands": .main, "land": .main, "instants": .main,
        "instant": .main, "sorceries": .main, "sorcery": .main, "artifacts": .main, "artifact": .main,
        "enchantments": .main, "enchantment": .main, "planeswalkers": .main, "planeswalker": .main,
        "battles": .main, "battle": .main, "spells": .main,
    ]

    public init(_ text: String) {
        var board = Deck.Board.main
        var hasHeadings = false
        var isAfterGap = false
        // Windows ends lines with two characters, which would look like a gap after each.
        let rows = text.replacing("\r\n", with: "\n").components(separatedBy: .newlines)
        for (index, row) in rows.enumerated() {
            var row = row.trimmingCharacters(in: .whitespaces.union(["\u{feff}"]))
            if row.isEmpty {
                isAfterGap = !lines.isEmpty
                continue
            }
            // "// Sideboard" is a heading in some lists and a comment in others.
            let isComment = row.hasPrefix("//") || row.hasPrefix("#")
            let title = row.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "/#:[] "))
                .replacing(/\ *\(\d+\)$/, with: "").trimmingCharacters(in: CharacterSet(charactersIn: ": "))
            if let heading = Self.headings[title] {
                board = heading
                hasHeadings = true
                continue
            }
            if isComment || title == "about" { continue }
            if row.lowercased().hasPrefix("name "), lines.isEmpty {
                name = String(row.dropFirst(5)).trimmingCharacters(in: .whitespaces)
                continue
            }
            var itsBoard = board
            if row.uppercased().hasPrefix("SB:") {
                itsBoard = .side
                hasHeadings = true
                row = row.dropFirst(3).trimmingCharacters(in: .whitespaces)
            } else if isAfterGap, !hasHeadings, board == .main {
                // Without headings, a gap comes before the sideboard.
                board = .side
                itsBoard = .side
            }
            isAfterGap = false
            guard let line = Self.line(row, number: index + 1, board: itsBoard) else {
                unread.append(row)
                continue
            }
            lines.append(line)
        }
        // A gap that wasn't before a sideboard: a sideboard has 15 cards at most.
        if !hasHeadings, lines.filter({ $0.board == .side }).reduce(0, { $0 + $1.quantity }) > 15 {
            for index in lines.indices { lines[index].board = .main }
        }
    }

    private static func line(_ row: String, number: Int, board: Deck.Board) -> Line? {
        guard let match = row.wholeMatch(of: /(?:(\d{1,4})\ *[xX]?\ +)?(.+)/) else { return nil }
        let quantity = match.1.flatMap { Int($0) } ?? 1
        guard quantity > 0 else { return nil }
        // Finishes, tags and categories that some sites put at the end.
        var rest = String(match.2)
        while let end = rest.firstMatch(of: /\ +(?:\*[A-Za-z]+\*|#.*|\^.*\^|<[^>]*>|\[[^\]]*\{[^\]]*\]|\[[A-Z][a-z][^\]]*\])$/) {
            rest.removeSubrange(end.range)
        }
        var line = Line(number: number, quantity: quantity, name: rest, board: board)
        if let set = rest.wholeMatch(of: /(.+?)\ +[(\[]([A-Za-z0-9_]{2,6})[)\]](?:\ +#?([^\ ]+))?/) {
            line.name = String(set.1)
            line.setCode = set.2.lowercased()
            line.collectorNumber = set.3.map(String.init)
        } else if let set = rest.wholeMatch(of: /\[([A-Za-z0-9_]{2,6})(?:[:#]([^\]]+))?\]\ +(.+)/) {
            line.name = String(set.3)
            line.setCode = set.1.lowercased()
            line.collectorNumber = set.2.map(String.init)
        }
        guard line.name.contains(where: \.isLetter) else { return nil }
        return line
    }
}
