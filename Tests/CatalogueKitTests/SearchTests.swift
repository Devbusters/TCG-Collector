import Foundation
import Samples
import Testing
@testable import CatalogueKit

@Suite final class SearchTests {
    let folder = FileManager.default.temporaryDirectory.appending(path: "tcg-tests-\(UUID())")

    deinit { try? FileManager.default.removeItem(at: folder) }

    @Test func readsTheSyntax() {
        func root(_ text: String) -> SearchQuery.Node? { SearchQuery(text).root }
        func term(_ key: String, _ comparison: SearchQuery.Comparison, _ value: String) -> SearchQuery.Node {
            .term(.init(key: key, comparison: comparison, value: value, text: key + comparison.rawValue + value))
        }
        #expect(root("t:elf mv<=3") == .all([term("t", .matches, "elf"), term("mv", .atMost, "3")]))
        #expect(root("-t:elf or (bolt r>=rare)")
            == .any([.not(term("t", .matches, "elf")), .all([.word("bolt"), term("r", .atLeast, "rare")])]))
        #expect(root("!\"Fire // Ice\"") == .exactName("Fire // Ice"))
        // Straight or curly quotes, and a filter still being typed.
        guard case .term(let quoted) = root("o:“draw a card”") else { return #expect(Bool(false)) }
        #expect(quoted.value == "draw a card")
        #expect(root("t:") == nil && !SearchQuery("t:").isPlain)
        #expect(root("(t:elf") == term("t", .matches, "elf") && root("t:elf)") == term("t", .matches, "elf"))
        #expect(root(") ( or -") == .word("-"))
        // A space after the colon still means the filter, if a plain word follows.
        #expect(SearchQuery("legal: modern t:elf").root.map { "\($0)" }?.contains("modern") == true)
        guard case .term(let spaced) = root("legal: modern") else { return #expect(Bool(false)) }
        #expect(spaced.key == "legal" && spaced.value == "modern")
        #expect(root("t: c:g") == term("c", .matches, "g") && root("t: or c:g") == term("c", .matches, "g"))
        // Nothing typed on the way to a search may crash.
        let long = "-(t:elf or !\"Fire // Ice\") o:\"a b\" c>=wu 'x (("
        for end in long.indices { _ = root(String(long[..<end])); _ = root(String(long[end...])) }
    }

    @Test(arguments: ["light bol", "lea 161", "Circle of Protection: Red", "Fire // Ice", "Do or Die", "+2 Mace",
                      "Will-o'-the-Wisp", "Question Elemental?", "Henzie \"Toolbox", ""])
    func leavesNamesAlone(_ text: String) { #expect(SearchQuery(text).isPlain) }

    @Test(arguments: [
        ("t:goblin", ["Guide"]), ("c:r", ["Guide", "Shock", "Spitfire"]), ("c=r t:instant", ["Shock"]),
        ("-c:r", ["Angel", "Island", "Lurker // Watcher", "Séance"]), ("c:c", ["Island", "Lurker // Watcher"]),
        // Each side of a card that transforms has colours of its own.
        ("c=u", ["Lurker // Watcher"]), ("id<=uw", ["Angel", "Island", "Lurker // Watcher", "Séance"]),
        ("c:m", ["Spitfire"]), ("c>=izzet", ["Spitfire"]), ("m:{U/R}", ["Spitfire"]), ("m>=2w", ["Angel", "Séance"]),
        ("mv=4 or mv=5", ["Angel", "Séance"]), ("mv:odd", ["Angel", "Guide", "Lurker // Watcher", "Shock", "Spitfire"]),
        ("pow>tou", ["Guide", "Lurker // Watcher"]), ("pow>=4", ["Angel"]), ("kw:flying", ["Angel"]),
        ("o:\"deals 2 damage\"", ["Shock"]), ("o:~", ["Guide", "Shock"]), ("o:reminder", []), ("fo:reminder", ["Angel"]),
        ("f:modern", ["Angel", "Guide", "Island", "Lurker // Watcher", "Shock", "Spitfire"]), ("banned:modern", ["Séance"]),
        ("r>=rare", ["Angel"]), ("r<rare t:creature", ["Guide", "Lurker // Watcher", "Spitfire"]), ("s:two", ["Shock"]),
        ("s:\"set one\" t:instant", ["Shock"]), ("a:guay", ["Angel"]), ("ft:sea", ["Island"]), ("cn>5", ["Séance"]),
        ("year<2000", ["Shock"]), ("date>=2020-01-01 mv=0", ["Island"]), ("eur<1", ["Shock"]), ("usd>1", ["Angel"]),
        ("is:foil", ["Angel"]), ("is:permanent -t:creature", ["Island", "Séance"]), ("not:permanent", ["Shock"]),
        ("is:commander", ["Angel"]), ("is:owned", ["Shock"]), ("-is:owned t:instant", []), ("is:reprint", ["Shock"]),
        ("!seance", ["Séance"]), ("!watcher", ["Lurker // Watcher"]), ("isl t:land", ["Island"]),
        ("(t:goblin or t:angel) -c:r", ["Angel"]), ("\"set one\"", []),
    ] as [(String, [String])])
    func finds(_ text: String, _ names: [String]) async throws {
        let found = try await catalogue().find(text, owned: ["one-2"])
        #expect(found.printings.map(\.name).sorted() == names.sorted() && found.problems.isEmpty)
        #expect(found.total == names.count && found.firstIsMatch == (names.count == 1))
    }

    @Test func listsOnePrintingOrAll() async throws {
        let catalogue = try await catalogue()
        #expect(try await catalogue.find("t:instant").printings.map(\.id) == ["two-2"])
        #expect(try await catalogue.find("t:instant unique:prints").printings.map(\.id) == ["two-2", "one-2"])
        #expect(try await catalogue.find("t:instant", inSet: "one").printings.map(\.id) == ["one-2"])
        // The printing that's owned is the one to show.
        #expect(try await catalogue.find("is:owned", owned: ["one-2"]).printings.map(\.id) == ["one-2"])
        #expect(try await catalogue.find("-is:owned t:instant unique:prints", owned: ["one-2"]).printings.map(\.id) == ["two-2"])
        let some = try await catalogue.find("f:modern", limit: 2)
        #expect(some.printings.count == 2 && some.total == 6 && !some.firstIsMatch)
    }

    @Test func saysWhatItDoesNotUnderstand() async throws {
        let catalogue = try await catalogue()
        let some = try await catalogue.find("t:goblin zz:1 pow:big place:box")
        #expect(some.printings.map(\.name) == ["Guide"] && some.problems.count == 3)
        // Nothing usable must not look like a search that found everything.
        let none = try await catalogue.find("zz:1")
        #expect(none.printings.isEmpty && none.problems.count == 1)
        #expect(try await catalogue.find("t:").printings.count == 8)
    }

    @Test func findsTheCardInADeckList() async throws {
        let catalogue = try await catalogue()
        let shock = try await catalogue.deckCard(named: "shock", setCode: "one", number: "2")
        #expect(shock?.cardID == "Shock" && shock?.printingID == "one-2")
        #expect(try await catalogue.deckCard(named: "Shock", setCode: "one", number: "1")?.printingID == nil)
        #expect(try await catalogue.deckCard(named: "Lurker", setCode: nil, number: nil)?.name == "Lurker // Watcher")
        #expect(try await catalogue.deckCard(named: "Lurker / Watcher", setCode: nil, number: nil) != nil)
        #expect(try await catalogue.deckCard(named: "Seance", setCode: nil, number: nil)?.name == "Séance")
        #expect(try await catalogue.deckCard(named: "No Such Card", setCode: nil, number: nil) == nil)

        let facts = try await catalogue.deckFacts(ofCards: ["Shock", "Island", "Séance", "gone"])
        #expect(facts.count == 3 && facts["Shock"]?.printings.map(\.id) == ["two-2", "one-2"])
        func problem(_ card: String, _ copies: Int, _ format: String) -> String? {
            facts[card]!.problem(copies: copies, format: format, formatName: "It")
        }
        #expect(problem("Shock", 4, "modern") == nil && problem("Shock", 5, "modern") == "Only 4 allowed in It")
        #expect(problem("Shock", 2, "commander") == "Only 1 allowed in It" && problem("Island", 30, "commander") == nil)
        #expect(problem("Séance", 1, "modern") == "Banned in It" && problem("Séance", 1, "legacy") == "Not legal in It")
    }

    private func catalogue() async throws -> Catalogue {
        let file = folder.appending(path: "cards.gz")
        try SampleCards.write(Self.cards, to: file)
        return try await CatalogueStore(folder: folder).replace(with: file, sourceDate: .now)
    }

    private static let cards = [
        card("Guide", "one", "1", type: "Creature — Goblin", cost: "{R}", mv: 1, colors: "R", text: "When this creature dies, draw a card.", power: "2/1"),
        card("Shock", "one", "2", type: "Instant", cost: "{R}", mv: 1, colors: "R", text: "Shock deals 2 damage to any target.", released: "1998-01-01"),
        card("Shock", "two", "2", type: "Instant", cost: "{R}", mv: 1, colors: "R", text: "Shock deals 2 damage to any target.", released: "2022-01-01",
             extra: #""prices": {"eur": "0.50"}"#),
        card("Angel", "one", "3", type: "Legendary Creature — Angel", cost: "{3}{W}{W}", mv: 5, colors: "W", text: "Flying (A reminder.)", power: "4/4", rarity: "mythic",
             extra: #""prices": {"usd_foil": "12.00"}, "keywords": ["Flying"], "artist": "Rebecca Guay", "finishes": ["foil"]"#),
        card("Island", "one", "4", type: "Basic Land — Island", cost: "", mv: 0, colors: "", text: "({T}: Add {U}.)", identity: "U",
             extra: #""prices": {}, "flavor_text": "The sea.""#),
        card("Spitfire", "one", "5", type: "Creature — Wizard", cost: "{U/R}{U/R}{1}", mv: 3, colors: "UR", text: "", power: "2/2"),
        card("Séance", "one", "6", type: "Enchantment", cost: "{2}{W}{W}", mv: 4, colors: "W", text: "", modern: "banned"),
        #"{"id": "one-05", "oracle_id": "lurker", "name": "Lurker // Watcher", "lang": "en", "layout": "transform", "released_at": "2021-01-01", "set": "one", "set_name": "Set One", "collector_number": "05", "rarity": "common", "finishes": ["nonfoil"], "games": ["paper"], "prices": {}, "cmc": 1, "color_identity": ["U"], "legalities": {"modern": "legal", "commander": "legal"}, "card_faces": [{"name": "Lurker", "colors": ["U"], "mana_cost": "{U}", "type_line": "Creature — Human", "oracle_text": "Hexproof", "power": "1", "toughness": "1"}, {"name": "Watcher", "colors": [], "mana_cost": "", "type_line": "Creature — Eldrazi", "oracle_text": "Hexproof", "power": "3", "toughness": "2"}]}"#,
    ]

    private static func card(
        _ name: String, _ set: String, _ number: String, type: String, cost: String, mv: Int, colors: String,
        text: String, power: String? = nil, rarity: String = "common", released: String = "2021-01-01",
        identity: String? = nil, modern: String = "legal", extra: String = #""prices": {}"#
    ) -> String {
        func list(_ text: String) -> String { "[" + text.map { "\"\($0)\"" }.joined(separator: ", ") + "]" }
        let finishes = extra.contains("finishes") ? "" : #""finishes": ["nonfoil"], "#
        let size = power.map { let both = $0.split(separator: "/"); return "\"power\": \"\(both[0])\", \"toughness\": \"\(both[1])\", " } ?? ""
        return """
            {"id": "\(set)-\(number)", "oracle_id": "\(name)", "name": "\(name)", "lang": "en", "layout": "normal",
            "released_at": "\(released)", "set": "\(set)", "set_name": "Set \(set.capitalized)", "collector_number": "\(number)",
            "rarity": "\(rarity)", "games": ["paper"], "mana_cost": "\(cost)", "cmc": \(mv), "type_line": "\(type)",
            "oracle_text": "\(text)", "colors": \(list(colors)), "color_identity": \(list(identity ?? colors)), \(size)\(finishes)
            "legalities": {"modern": "\(modern)", "commander": "legal", "legacy": "not_legal"}, \(extra)}
            """.replacing("\n", with: " ")
    }
}
