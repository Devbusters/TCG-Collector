import Foundation

/// A search typed in Scryfall's style, such as `t:goblin c:r (eur<1 or is:foil) -o:haste`.
public struct SearchQuery: Sendable, Equatable {
    public enum Comparison: String, Sendable {
        case matches = ":", equal = "=", notEqual = "!=", less = "<", atMost = "<=", more = ">", atLeast = ">="
    }

    public struct Term: Sendable, Equatable {
        /// The filter's name as typed, in lowercase.
        public var key: String
        public var comparison: Comparison
        public var value: String
        /// As typed, to say which one isn't understood.
        public var text: String
    }

    public indirect enum Node: Sendable, Equatable {
        case word(String)
        /// The whole name, typed as `!"Fire // Ice"`.
        case exactName(String)
        case term(Term)
        case not(Node)
        case all([Node])
        case any([Node])
    }

    /// Nil if there's nothing to look for yet.
    public let root: Node?
    /// Whether it's only words, so it means a name, or a set and number.
    public let isPlain: Bool

    public init(_ text: String) {
        var parser = Parser(text)
        let node = parser.parse()
        isPlain = !parser.foundSyntax
        root = node
    }

    private struct Parser {
        private let characters: [Character]
        private var index = 0
        /// Stays false for "Do or Die", where "or" is part of a name.
        private(set) var foundSyntax = false

        init(_ text: String) {
            // Typing curly quotes is easy on a Mac.
            characters = text.map { "“”".contains($0) ? "\"" : $0 }
        }

        mutating func parse() -> Node? {
            var groups: [Node] = []
            while index < characters.count {
                if let node = either() { groups.append(node) }
                // A closing bracket without an opening one.
                if index < characters.count, characters[index] == ")" { index += 1 }
            }
            return Self.combined(groups, Node.all)
        }

        private static func combined(_ nodes: [Node], _ join: ([Node]) -> Node) -> Node? {
            nodes.count > 1 ? join(nodes) : nodes.first
        }

        private mutating func skipSpaces() {
            while index < characters.count, characters[index].isWhitespace { index += 1 }
        }

        private var isAtEnd: Bool { index >= characters.count || characters[index] == ")" }

        /// Whether the next word is `word` on its own.
        private func isNext(_ word: String) -> Bool {
            let end = index + word.count
            guard end <= characters.count, String(characters[index..<end]).lowercased() == word
            else { return false }
            return end == characters.count || characters[end].isWhitespace || "()".contains(characters[end])
        }

        private mutating func either() -> Node? {
            var options: [Node] = []
            while true {
                if let option = every() { options.append(option) }
                skipSpaces()
                guard !isAtEnd, isNext("or") else { break }
                index += 2
            }
            return Self.combined(options, Node.any)
        }

        private mutating func every() -> Node? {
            var nodes: [Node] = []
            while true {
                skipSpaces()
                if isAtEnd || isNext("or") { break }
                if isNext("and") { index += 3; continue }
                if let node = one() { nodes.append(node) }
            }
            return Self.combined(nodes, Node.all)
        }

        private mutating func one() -> Node? {
            if characters[index] == "-", index + 1 < characters.count, !characters[index + 1].isWhitespace {
                index += 1
                foundSyntax = true
                return one().map(Node.not)
            }
            if characters[index] == "(" {
                index += 1
                foundSyntax = true
                let node = either()
                if index < characters.count { index += 1 } // the closing bracket
                return node
            }
            if characters[index] == "!", index + 1 < characters.count, !characters[index + 1].isWhitespace {
                index += 1
                foundSyntax = true
                let name = value()
                return name.isEmpty ? nil : .exactName(name)
            }
            if "\"".contains(characters[index]), characters[(index + 1)...].contains("\"") {
                foundSyntax = true
                let phrase = value()
                return phrase.isEmpty ? nil : .word(phrase)
            }
            let start = index
            if let term = term() { return term }
            // A filter without a value is still being typed.
            return index == start ? word() : nil
        }

        private mutating func term() -> Node? {
            let start = index
            var end = index
            while end < characters.count, characters[end].isLetter { end += 1 }
            guard end > start, end < characters.count else { return nil }
            let key = String(characters[start..<end]).lowercased()
            let two = String(characters[end..<min(end + 2, characters.count)])
            guard let comparison = SearchQuery.Comparison(rawValue: two)
                    ?? SearchQuery.Comparison(rawValue: String(two.prefix(1))) else { return nil }
            index = end + comparison.rawValue.count
            let value = value(orAfterSpaceFor: key)
            if value.isEmpty {
                // Part of a name, as in "Circle of Protection: Red", or a filter still being typed.
                guard SearchFilter.isKnown(key) else {
                    index = start
                    return nil
                }
                foundSyntax = true
                return nil
            }
            foundSyntax = true
            return .term(Term(key: key, comparison: comparison, value: value,
                              text: String(characters[start..<index])))
        }

        /// Also reads `legal: modern`, with a space, if it's clear that the next word belongs to it.
        private mutating func value(orAfterSpaceFor key: String) -> String {
            let start = index
            let value = value()
            guard value.isEmpty, index == start, SearchFilter.isKnown(key) else { return value }
            skipSpaces()
            if !isAtEnd, !isNext("or"), !isNext("and"), !"(-!".contains(characters[index]) {
                let next = self.value()
                if !next.contains(where: { ":=<>".contains($0) }) { return next }
            }
            index = start
            return ""
        }

        /// What follows a filter's name: up to a space, or everything in quotes.
        private mutating func value() -> String {
            guard index < characters.count else { return "" }
            if "\"'".contains(characters[index]),
               let end = characters[(index + 1)...].firstIndex(of: characters[index]) {
                defer { index = end + 1 }
                return String(characters[(index + 1)..<end])
            }
            let start = index
            while index < characters.count, !characters[index].isWhitespace, characters[index] != ")" { index += 1 }
            return String(characters[start..<index])
        }

        private mutating func word() -> Node? {
            let start = index
            while index < characters.count, !characters[index].isWhitespace, !"()".contains(characters[index]) { index += 1 }
            if index == start { index += 1 }
            let word = String(characters[start..<index]).filter { $0 != "\"" }
            return word.isEmpty ? nil : .word(word)
        }
    }
}
