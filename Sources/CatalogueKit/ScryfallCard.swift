import Foundation

/// The parts of a Scryfall card object the catalogue uses.
struct ScryfallCard: Decodable {
    struct Face: Decodable {
        var name: String
        var oracleId: String?
        var flavorName: String?
        var printedName: String?
        var manaCost: String?
        var typeLine: String?
        var oracleText: String?
        var power: String?
        var toughness: String?
        var loyalty: String?
        var defense: String?
        var flavorText: String?
        var colors: [String]?
        var imageUris: [String: String]?
    }

    var id: String
    var oracleId: String?
    private var fullName: String
    var layout: String?
    var flavorName: String?
    var printedName: String?
    var lang: String
    var releasedAt: String
    var set: String
    var setName: String
    var collectorNumber: String
    var rarity: String
    var artist: String?
    var finishes: [String]
    var games: [String]
    var edhrecRank: Int?
    var manaCost: String?
    var cmc: Double?
    var typeLine: String?
    var oracleText: String?
    var power: String?
    var toughness: String?
    var loyalty: String?
    var defense: String?
    var flavorText: String?
    var colors: [String]?
    var colorIdentity: [String]?
    var keywords: [String]?
    var legalities: [String: String]?
    var imageUris: [String: String]?
    var cardFaces: [Face]?
    var prices: [String: String?]

    var isPaper: Bool { games.contains("paper") }

    /// Cards that differ on each side keep the ID on their faces.
    var cardID: String { oracleId ?? cardFaces?.first?.oracleId ?? id }

    /// Whether it's a special printing with the same card on both sides.
    var isReversible: Bool { layout == "reversible_card" }

    /// The faces, without the ones a reversible printing repeats.
    private var distinctFaces: [Face] {
        let faces = cardFaces ?? []
        guard isReversible else { return faces }
        return faces.enumerated().filter { index, face in
            !faces[..<index].contains { $0.name == face.name }
        }.map(\.element)
    }

    /// Reversible printings give the name twice, as in "Steam Vents // Steam Vents".
    var name: String {
        isReversible ? distinctFaces.map(\.name).joined(separator: " // ") : fullName
    }

    var rules: [CardFace] {
        if distinctFaces.isEmpty {
            return [CardFace(
                name: name, manaCost: manaCost, type: typeLine, text: oracleText, power: power,
                toughness: toughness, loyalty: loyalty, defense: defense)]
        }
        return distinctFaces.map {
            CardFace(
                name: $0.name, manaCost: $0.manaCost, type: $0.typeLine, text: $0.oracleText,
                power: $0.power, toughness: $0.toughness, loyalty: $0.loyalty, defense: $0.defense,
                colors: colors == nil ? $0.colors : nil)
        }
    }

    /// In the order of `rules`. Nil if there isn't any.
    var flavorTexts: [String]? {
        let texts = distinctFaces.isEmpty ? [flavorText ?? ""]
            : distinctFaces.map { $0.flavorText ?? "" }
        return texts.allSatisfy(\.isEmpty) ? nil : texts
    }

    /// Other names printed on the card, so it can be found by what it says.
    var otherNames: [String] {
        let names = [flavorName, printedName]
            + (cardFaces ?? []).flatMap { [$0.flavorName, $0.printedName] }
        return names.compactMap { $0 }
    }

    var facts: MagicFacts {
        let faces = cardFaces ?? []
        let faceColors = faces.flatMap { $0.colors ?? [] }
        return MagicFacts(
            colors: colors ?? ["W", "U", "B", "R", "G"].filter(faceColors.contains),
            manaCost: manaCost ?? faces.first?.manaCost,
            type: typeLine ?? faces.first?.typeLine
        )
    }

    /// One entry per face that has its own image.
    var images: [PrintingImage] {
        let sources = imageUris.map { [$0] } ?? (cardFaces ?? []).compactMap(\.imageUris)
        return sources.compactMap { uris in
            guard let grid = uris["grid"] ?? uris["normal"],
                  let display = uris["display"] ?? uris["large"] else { return nil }
            return PrintingImage(grid: grid, display: display)
        }
    }

    /// Finish, currency and amount in cents, for each price Scryfall has.
    var priceList: [(finish: String, currency: String, cents: Int)] {
        let keys = [
            ("usd", "nonfoil", "USD"), ("usd_foil", "foil", "USD"), ("usd_etched", "etched", "USD"),
            ("eur", "nonfoil", "EUR"), ("eur_foil", "foil", "EUR"), ("eur_etched", "etched", "EUR"),
        ]
        return keys.compactMap { key, finish, currency in
            guard let text = prices[key] ?? nil,
                  let amount = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX"))
            else { return nil }
            return (finish, currency, NSDecimalNumber(decimal: amount * 100).intValue)
        }
    }

    enum CodingKeys: String, CodingKey {
        case id, lang, set, rarity, artist, finishes, games, colors, prices, layout, cmc
        case power, toughness, loyalty, defense, keywords, legalities
        case fullName = "name", oracleText = "oracle_text", flavorText = "flavor_text"
        case colorIdentity = "color_identity"
        case oracleId = "oracle_id", flavorName = "flavor_name", printedName = "printed_name"
        case releasedAt = "released_at", setName = "set_name"
        case collectorNumber = "collector_number", edhrecRank = "edhrec_rank"
        case manaCost = "mana_cost", typeLine = "type_line"
        case imageUris = "image_uris", cardFaces = "card_faces"
    }
}

/// One ruling in Scryfall's rulings file.
struct ScryfallRuling: Decodable {
    var oracleId: String
    var publishedAt: String
    var comment: String

    enum CodingKeys: String, CodingKey {
        case oracleId = "oracle_id", publishedAt = "published_at", comment
    }
}

extension ScryfallCard.Face {
    enum CodingKeys: String, CodingKey {
        case name, colors, power, toughness, loyalty, defense
        case oracleText = "oracle_text", flavorText = "flavor_text"
        case oracleId = "oracle_id", flavorName = "flavor_name", printedName = "printed_name"
        case manaCost = "mana_cost", typeLine = "type_line", imageUris = "image_uris"
    }
}
