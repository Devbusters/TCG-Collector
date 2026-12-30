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
        var colors: [String]?
        var imageUris: [String: String]?
    }

    var id: String
    var oracleId: String?
    var name: String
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
    var typeLine: String?
    var colors: [String]?
    var imageUris: [String: String]?
    var cardFaces: [Face]?
    var prices: [String: String?]

    var isPaper: Bool { games.contains("paper") }

    /// Cards that differ on each side keep the ID on their faces.
    var cardID: String { oracleId ?? cardFaces?.first?.oracleId ?? id }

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
        case id, name, lang, set, rarity, artist, finishes, games, colors, prices
        case oracleId = "oracle_id", flavorName = "flavor_name", printedName = "printed_name"
        case releasedAt = "released_at", setName = "set_name"
        case collectorNumber = "collector_number", edhrecRank = "edhrec_rank"
        case manaCost = "mana_cost", typeLine = "type_line"
        case imageUris = "image_uris", cardFaces = "card_faces"
    }
}

extension ScryfallCard.Face {
    enum CodingKeys: String, CodingKey {
        case name, colors
        case oracleId = "oracle_id", flavorName = "flavor_name", printedName = "printed_name"
        case manaCost = "mana_cost", typeLine = "type_line", imageUris = "image_uris"
    }
}
