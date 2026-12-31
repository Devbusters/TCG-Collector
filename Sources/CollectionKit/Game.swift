/// The choices a game offers for describing a copy of a card.
public struct Game: Sendable, Equatable {
    public struct Option: Identifiable, Sendable, Equatable {
        public var id: String
        public var name: String
    }

    public var id: String
    public var conditions: [Option]
    public var languages: [Option]
    public var finishes: [Option]
    /// Ways to play that decks are built for.
    public var formats: [Option]

    public func name(ofCondition id: String) -> String { Self.name(id, in: conditions) }
    public func name(ofLanguage id: String) -> String { Self.name(id, in: languages) }
    public func name(ofFinish id: String) -> String { Self.name(id, in: finishes) }

    public func name(ofFormat id: String) -> String { Self.name(id, in: formats) }

    private static func name(_ id: String, in options: [Option]) -> String {
        options.first { $0.id == id }?.name ?? id
    }

    public static let magic = Game(
        id: "magic",
        // Cardmarket's scale.
        conditions: [
            Option(id: "MT", name: "Mint"),
            Option(id: "NM", name: "Near Mint"),
            Option(id: "EX", name: "Excellent"),
            Option(id: "GD", name: "Good"),
            Option(id: "LP", name: "Light Played"),
            Option(id: "PL", name: "Played"),
            Option(id: "PO", name: "Poor"),
        ],
        // Scryfall's language codes.
        languages: [
            Option(id: "en", name: "English"),
            Option(id: "pt", name: "Portuguese"),
            Option(id: "es", name: "Spanish"),
            Option(id: "fr", name: "French"),
            Option(id: "de", name: "German"),
            Option(id: "it", name: "Italian"),
            Option(id: "ja", name: "Japanese"),
            Option(id: "ko", name: "Korean"),
            Option(id: "ru", name: "Russian"),
            Option(id: "zhs", name: "Simplified Chinese"),
            Option(id: "zht", name: "Traditional Chinese"),
        ],
        finishes: [
            Option(id: "nonfoil", name: "Nonfoil"),
            Option(id: "foil", name: "Foil"),
            Option(id: "etched", name: "Etched"),
        ],
        // Scryfall's names.
        formats: [
            Option(id: "commander", name: "Commander"),
            Option(id: "standard", name: "Standard"),
            Option(id: "pioneer", name: "Pioneer"),
            Option(id: "modern", name: "Modern"),
            Option(id: "legacy", name: "Legacy"),
            Option(id: "vintage", name: "Vintage"),
            Option(id: "pauper", name: "Pauper"),
            Option(id: "premodern", name: "Premodern"),
            Option(id: "paupercommander", name: "Pauper Commander"),
            Option(id: "duel", name: "Duel Commander"),
            Option(id: "oathbreaker", name: "Oathbreaker"),
            Option(id: "brawl", name: "Brawl"),
            Option(id: "historic", name: "Historic"),
        ]
    )
}
