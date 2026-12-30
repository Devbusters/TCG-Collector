import Foundation
import zlib

public enum SampleCards {
    /// Writes a gzipped file in the format of Scryfall's daily download.
    public static func write(_ lines: [String] = cards, to url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let file = gzopen(url.path, "wb") else { throw CocoaError(.fileWriteUnknown) }
        for line in lines { gzputs(file, line + "\n") }
        gzclose(file)
    }

    public static let cards = [
        card("Lightning Bolt", set: "lea", number: "161", released: "1993-08-05", rank: 161,
             extra: #""prices": {"usd": "630.00", "usd_foil": null, "eur": "375.46", "tix": null}"#),
        card("Lightning Bolt", set: "m10", number: "146", released: "2009-07-17", rank: 161),
        card("Lightning Helix", set: "rav", number: "213", released: "2005-10-07", rank: 900),
        card("Helix", set: "tst", number: "1", released: "2020-01-01"),
        card("Card Fourteen", set: "m10", number: "14", released: "2009-07-17"),
        card("Urza's Tower", set: "atq", number: "85", released: "1994-03-04"),
        card("Séance", set: "dka", number: "20", released: "2012-02-03"),
        card("Zilortha, Strength Incarnate", set: "iko", number: "275", released: "2020-04-24",
             extra: #""prices": {}, "flavor_name": "Godzilla, King of the Monsters""#),
        card("Delver of Secrets // Insectile Aberration", set: "isd", number: "51",
             released: "2011-09-30", finishes: #"["nonfoil", "foil"]"#, extra: #"""
             "prices": {}, "card_faces": [
             {"name": "Delver of Secrets", "colors": ["U"], "image_uris": {"grid": "front-grid", "display": "front"}},
             {"name": "Insectile Aberration", "colors": ["U"], "image_uris": {"grid": "back-grid", "display": "back"}}]
             """#),
        card("Digital Only", set: "dig", number: "1", released: "2020-01-01", games: #"["arena"]"#),
    ]

    private static func card(
        _ name: String, set: String, number: String, released: String, rank: Int? = nil,
        finishes: String = #"["nonfoil"]"#, games: String = #"["paper"]"#,
        extra: String = #""prices": {}"#
    ) -> String {
        """
        {"id": "\(set)-\(number)", "oracle_id": "\(name)", "name": "\(name)", "lang": "en",
        "released_at": "\(released)", "set": "\(set)", "set_name": "Set \(set)",
        "collector_number": "\(number)", "rarity": "common", "finishes": \(finishes),
        "games": \(games), "edhrec_rank": \(rank.map(String.init) ?? "null"), \(extra)}
        """.replacing("\n", with: " ")
    }
}
