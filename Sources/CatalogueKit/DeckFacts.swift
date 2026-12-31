import Foundation

/// What building a deck needs to know about a card.
public struct DeckFacts: Sendable, Equatable {
    public var name: String
    /// Written like "{2}{W/U}".
    public var manaCost: String?
    public var type: String
    public var manaValue: Double
    /// "legal", "restricted" or "banned" by format. Formats where it isn't legal are left out.
    public var legalities: [String: String]
    /// Whether a deck can have as many as it likes, as with basic lands.
    public var hasNoLimit: Bool
    /// Newest first.
    public var printings: [CataloguedCard]

    private static let singletons: Set = [
        "commander", "paupercommander", "duel", "oathbreaker", "brawl", "standardbrawl", "gladiator", "predh",
    ]

    /// Why a deck for this format can't have this many copies. Nil if it can.
    /// - Parameter formatName: how to call the format.
    public func problem(copies: Int, format: String, formatName: String) -> String? {
        switch legalities[format] {
        case nil: return "Not legal in \(formatName)"
        case "banned": return "Banned in \(formatName)"
        case "restricted" where copies > 1: return "Restricted to 1 in \(formatName)"
        default:
            let most = Self.singletons.contains(format) ? 1 : 4
            return hasNoLimit || copies <= most ? nil : "Only \(most) allowed in \(formatName)"
        }
    }
}

/// A card that can picture a deck.
public struct DeckArt: Sendable, Equatable {
    public var printing: Printing
    /// Higher stands out more. Below zero for lands.
    public var rank: Double
}

extension Catalogue {
    /// Facts by the source's ID of the card. Cards the catalogue doesn't have are left out.
    public func deckFacts(ofCards ids: [String]) async throws -> [String: DeckFacts] {
        let index = try await searchIndex()
        let list = String(decoding: try JSONEncoder().encode(ids), as: UTF8.self)
        let found = try await cards(from: """
            json_each(?) AS wanted
            JOIN card AS wanted_card ON wanted_card.source_id = wanted.value
            JOIN printing ON printing.card_id = wanted_card.id
            """, argument: list)
        let anyNumber = SearchText("a deck can have any number"), upTo = SearchText("a deck can have up to")
        return Dictionary(grouping: found, by: \.printing.cardID).compactMapValues { printings in
            guard let card = index.card(withPrinting: printings[0].id) else { return nil }
            let type = printings[0].facts.type ?? ""
            return DeckFacts(
                name: printings[0].printing.name, manaCost: printings[0].facts.manaCost, type: type,
                manaValue: card.manaValue, legalities: card.legalities,
                hasNoLimit: type.hasPrefix("Basic") || card.faces.contains {
                    $0.fullText.contains(anyNumber) || $0.fullText.contains(upTo)
                },
                printings: printings.sorted {
                    ($1.printing.releasedAt, $0.printing.setCode) < ($0.printing.releasedAt, $1.printing.setCode)
                })
        }
    }

    /// Finds the printing to picture each card with, and how well the card stands for its deck.
    /// Cards the catalogue doesn't have are left out.
    public func deckArt(ofCards ids: Set<String>) async throws -> [String: DeckArt] {
        let index = try await searchIndex()
        let today = Date.now.formatted(.iso8601.year().month().day())
        let land = SearchText("land"), creature = SearchText("creature")
        var chosen: [String: (printing: String, rank: Double)] = [:]
        for card in index.cards where ids.contains(card.id) {
            let released = card.printings.first { index.printings[$0].released <= today }
            guard let number = released ?? card.printings.first else { continue }
            let printing = index.printings[number]
            let isLand = card.faces.first.map { $0.type.contains(land) && !$0.type.contains(creature) } ?? false
            // The rarest card, and of those the one that costs most.
            chosen[card.id] = (printing.id, isLand ? -1 : Double(printing.rarity) * 100 + card.manaValue)
        }
        let printings = try await printings(withIDs: chosen.values.map(\.printing))
        let byID = Dictionary(printings.map { ($0.id, $0) }) { first, _ in first }
        return chosen.compactMapValues { art in
            byID[art.printing].map { DeckArt(printing: $0, rank: art.rank) }
        }
    }

    /// Finds the card a line in a deck list means, and the printing if it names one.
    public func deckCard(
        named name: String, setCode: String?, number: String?
    ) async throws -> (cardID: String, name: String, printingID: String?)? {
        let index = try await searchIndex()
        var numbered: Printing?
        if let setCode, let number {
            let found = try await search("\(setCode) \(number)", limit: 1)
            if found.firstIsMatch { numbered = found.printings.first }
        }
        if let place = index.card(named: name) {
            let card = index.cards[place]
            let full = try await printings(withIDs: [index.printings[card.printings[0]].id])
            return (card.id, full.first?.name ?? name, numbered?.cardID == card.id ? numbered?.id : nil)
        }
        // A name printed on a special version, or one written a little differently.
        let similar = try await search(name)
        if let first = similar.printings.first, similar.firstIsMatch,
           similar.printings.allSatisfy({ $0.cardID == first.cardID }) {
            return (first.cardID, first.name, numbered?.cardID == first.cardID ? numbered?.id : nil)
        }
        return nil
    }
}

extension SearchIndex {
    func card(withPrinting id: String) -> Card? { printing(withID: id).map { cards[printings[$0].card] } }
}
