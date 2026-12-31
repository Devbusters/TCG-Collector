import Foundation
import GRDB
import Testing
import Samples
@testable import CatalogueKit

@Suite final class CatalogueTests {
    let folder = FileManager.default.temporaryDirectory.appending(path: "tcg-tests-\(UUID())")
    let date = Date(timeIntervalSince1970: 1_798_000_000)

    deinit { try? FileManager.default.removeItem(at: folder) }

    @Test func findsByNamePart() async throws {
        let catalogue = try await sample()
        #expect(try await names(catalogue, "light bol") == ["Lightning Bolt", "Lightning Bolt"])
        #expect(try await names(catalogue, "LIGHTNING") == ["Lightning Bolt", "Lightning Bolt", "Lightning Helix"])
        #expect(try await names(catalogue, "zzz").isEmpty)
    }

    @Test func putsExactNameThenMostPlayedFirst() async throws {
        let catalogue = try await sample()
        #expect(try await names(catalogue, "helix").first == "Helix")
        #expect(try await names(catalogue, "li").first == "Lightning Bolt")
    }

    @Test func newestPrintingFirst() async throws {
        let found = try await sample().search("lightning bolt").printings
        #expect(found.map(\.setCode) == ["m10", "lea"])
    }

    @Test func findsBySetAndNumber() async throws {
        let catalogue = try await sample()
        #expect(try await names(catalogue, "lea 161") == ["Lightning Bolt"])
        #expect(try await names(catalogue, "LEA 0161") == ["Lightning Bolt"])
        #expect(try await catalogue.search("m10 14").printings.map(\.collectorNumber) == ["14", "146"])
        #expect(try await names(catalogue, "lea %").isEmpty)
    }

    @Test func searchesInsideOneSet() async throws {
        let catalogue = try await sample()
        func search(_ text: String) async throws -> SearchResults {
            try await catalogue.search(text, inSet: "m10")
        }
        #expect(try await search("146").printings.map(\.name) == ["Lightning Bolt"])
        #expect(try await search("light").printings.map(\.setCode) == ["m10"])
        #expect(try await search("helix").printings.isEmpty)
        // Naming a set and number still reaches outside the locked set.
        #expect(try await search("lea 161").printings.map(\.setCode) == ["lea"])
    }

    @Test func listsCardsWhenNothingIsTyped() async throws {
        let catalogue = try await sample()
        let newest = try await catalogue.search("  ")
        #expect(newest.printings.first?.setCode == "iko" && newest.printings.count == 9)
        #expect(!newest.firstIsMatch)
        #expect(try await catalogue.search("", limit: 2).printings.count == 2)
        // A set is listed in full, whatever the limit, in number order.
        let set = try await catalogue.search("", inSet: "m10", limit: 1)
        #expect(set.printings.map(\.collectorNumber) == ["14", "146"])
    }

    @Test func saysWhetherTheNumberExists() async throws {
        let catalogue = try await sample()
        #expect(try await catalogue.search("14", inSet: "m10").firstIsMatch)
        let partial = try await catalogue.search("1", inSet: "m10")
        #expect(partial.printings.map(\.collectorNumber) == ["14", "146"])
        #expect(!partial.firstIsMatch)
        #expect(try await !catalogue.search("lea 16").firstIsMatch)
        #expect(try await catalogue.search("bolt").firstIsMatch)
        #expect(try await !catalogue.search("zzz").firstIsMatch)
    }

    @Test func looksUpPricesAndPrintings() async throws {
        let catalogue = try await sample()
        let bolt = try #require(try await catalogue.cards(withIDs: ["lea-161", "gone"])["lea-161"])
        #expect(bolt.price(finish: "nonfoil", currency: "EUR") == 37546)
        #expect(bolt.price(finish: "nonfoil", currency: "USD") == 63000)
        #expect(bolt.price(finish: "foil", currency: "EUR") == nil)

        let all = try await catalogue.printings(ofCard: bolt.printing.cardID)
        #expect(all.map(\.printing.setCode) == ["m10", "lea"])
        #expect(all[0].prices.isEmpty && all[1] == bolt)
    }

    @Test func listsSetsNewestFirst() async throws {
        let sets = try await sample().sets()
        #expect(sets.first?.code == "iko" || sets.first?.code == "tst")
        #expect(sets.last?.code == "lea")
        #expect(sets.count == 8)
    }

    @Test func countsHowMuchOfEachSetIsOwned() async throws {
        // A second printing of the Bolt in the same set.
        let extra = SampleCards.cards[1].replacing("146", with: "147")
        let file = try write(SampleCards.cards + [extra], name: "extra.gz")
        let catalogue = try await CatalogueStore(folder: folder).replace(with: file, sourceDate: date)
        func m10(_ owned: [String]) async throws -> SetProgress? {
            try await catalogue.setProgress(owned: owned).first { $0.id == "m10" }
        }
        let none = try #require(try await m10([]))
        #expect(none.printings == 3 && none.ownedPrintings == 0)
        #expect(none.cards == 2 && none.ownedCards == 0)
        let both = try #require(try await m10(["m10-146", "m10-147", "lea-161", "gone"]))
        #expect(both.printings == 3 && both.ownedPrintings == 2)
        #expect(both.cards == 2 && both.ownedCards == 1)
        let sets = try await catalogue.sets()
        #expect(try await catalogue.setProgress(owned: []).map(\.set) == sets)
    }

    @Test func findsNamesWithPunctuationAndAccents() async throws {
        let catalogue = try await sample()
        for query in ["urza's", "urzas tower", "urza’s tower", "Urza's Tower\""] {
            #expect(try await names(catalogue, query) == ["Urza's Tower"], "\(query)")
        }
        #expect(try await names(catalogue, "seance") == ["Séance"])
        #expect(try await names(catalogue, "\" OR *").isEmpty)
    }

    @Test func findsByOtherPrintedName() async throws {
        let catalogue = try await sample()
        #expect(try await names(catalogue, "godzilla") == ["Zilortha, Strength Incarnate"])
    }

    @Test func keepsBothFacesAndSkipsDigitalCards() async throws {
        let catalogue = try await sample()
        let delver = try #require(try await catalogue.search("insectile").printings.first)
        #expect(delver.images.map(\.grid) == ["front-grid", "back-grid"])
        #expect(delver.finishes == ["nonfoil", "foil"])
        #expect(try await names(catalogue, "digital").isEmpty)
        #expect(catalogue.info == CatalogueInfo(printingCount: 9, sourceDate: date))
    }

    @Test func readsPricesInCents() throws {
        let card = try JSONDecoder().decode(ScryfallCard.self, from: Data(SampleCards.cards[0].utf8))
        #expect(card.priceList.map(\.cents) == [63000, 37546])
        #expect(card.priceList.map(\.currency) == ["USD", "EUR"])
    }

    @Test func failedUpdateKeepsCurrentCatalogue() async throws {
        let store = CatalogueStore(folder: folder)
        _ = try await sample()

        let changedFormat = try write([#"{"something": "else"}"#], name: "changed.gz")
        await #expect(throws: CatalogueError.unexpectedFormat) {
            try await store.replace(with: changedFormat, sourceDate: date)
        }
        let cut = try write(SampleCards.cards, name: "cut.gz")
        try Data(contentsOf: cut).dropLast(200).write(to: cut)
        await #expect(throws: CatalogueError.unreadableDownload) {
            try await store.replace(with: cut, sourceDate: date)
        }

        let current = try #require(store.open())
        #expect(current.info.printingCount == 9)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path)
            .filter { $0.hasPrefix("catalogue") } == ["catalogue.sqlite"])
    }

    @Test func skipsAFileItAlreadyHas() async throws {
        let saved = try await sample().info.sourceDate
        #expect(!CatalogueStore.isNewer(date, than: saved))
        #expect(!CatalogueStore.isNewer(date.addingTimeInterval(-86_400), than: saved))
        #expect(CatalogueStore.isNewer(date.addingTimeInterval(86_400), than: saved))
        #expect(CatalogueStore.isNewer(date, than: nil))
    }

    @Test func readsBulkFileDetails() throws {
        let json = #"{"updated_at": "2026-12-30T10:06:35.128+00:00", "jsonl_download_uri": "https://example.com/a.gz"}"#
        let file = try ScryfallClient.decodeBulkFile(Data(json.utf8))
        #expect(file.url.absoluteString == "https://example.com/a.gz")
        #expect(abs(file.updatedAt.timeIntervalSince1970 - 1_798_625_195.128) < 0.01)
    }

    @Test func keepsWhatEachCardSays() async throws {
        let catalogue = try await sample(extra: [Self.steamVents, Self.reversible, Self.fire], rulings: [
            #"{"oracle_id": "vents", "source": "wotc", "published_at": "2020-01-02", "comment": "Second."}"#,
            #"{"oracle_id": "vents", "source": "wotc", "published_at": "2019-01-02", "comment": "First."}"#,
            #"{"oracle_id": "fire", "source": "wotc", "published_at": "2019-01-02", "comment": "First."}"#,
            #"{"oracle_id": "digital", "source": "wotc", "published_at": "2019-01-02", "comment": "Lost."}"#,
        ])
        let vents = try #require(try await catalogue.rules(ofCard: "vents"))
        #expect(vents.faces == [CardFace(name: "Steam Vents", manaCost: "", type: "Land", text: "{T}: Add {U}.")])
        #expect(vents.legalities == ["modern": "legal", "vintage": "restricted"])
        #expect(vents.colorIdentity == ["U", "R"] && vents.keywords == ["Shock"])
        #expect(vents.rulings.map(\.text) == ["First.", "Second."])
        #expect(try await catalogue.flavorText(ofPrinting: "rev-1").isEmpty)

        let fire = try #require(try await catalogue.rules(ofCard: "fire"))
        #expect(fire.faces.map(\.name) == ["Fire", "Ice"] && fire.faces.map(\.power) == ["1", nil])
        #expect(fire.manaValue == 4 && fire.rulings.count == 1)
        #expect(try await catalogue.flavorText(ofPrinting: "apc-128") == ["", "Cold."])
        #expect(try await catalogue.rules(ofCard: "gone") == nil)
    }

    @Test func namesReversibleCardsOnce() async throws {
        // Whichever printing comes first.
        for extra in [[Self.steamVents, Self.reversible], [Self.reversible, Self.steamVents], [Self.reversible]] {
            let catalogue = try await sample(extra: extra)
            #expect(try await Set(names(catalogue, "steam")) == ["Steam Vents"])
            #expect(try await catalogue.rules(ofCard: "vents")?.faces.count == 1)
        }
    }

    @Test func usesTheNewestOfTheIncludedAndDownloadedCatalogues() async throws {
        let file = try write(SampleCards.cards, name: "cards.gz")
        let appFolder = folder.appending(path: "app")
        _ = try await CatalogueStore(folder: appFolder).replace(with: file, sourceDate: date)
        let included = appFolder.appending(path: "catalogue.sqlite")
        let store = CatalogueStore(folder: folder, included: included)
        #expect(store.open()?.info.sourceDate == date && store.open()?.file == included)

        _ = try await store.replace(with: file, sourceDate: date.addingTimeInterval(-86_400))
        #expect(store.open()?.file == included)
        let newer = try await store.replace(with: file, sourceDate: date.addingTimeInterval(86_400))
        #expect(newer.file != included && store.open()?.file == newer.file)

        // One from an earlier version of the app can't be used.
        let old = try DatabaseQueue(path: newer.file.path)
        try await old.write { try $0.execute(sql: "PRAGMA user_version = 1") }
        #expect(store.open()?.file == included)
        #expect(CatalogueStore(folder: folder, included: folder.appending(path: "none")).open() == nil)
    }

    private static let steamVents = """
        {"id": "grn-257", "oracle_id": "vents", "name": "Steam Vents", "lang": "en", "layout": "normal", \
        "released_at": "2018-10-05", "set": "grn", "set_name": "Guilds", "collector_number": "257", \
        "rarity": "rare", "finishes": ["nonfoil"], "games": ["paper"], "prices": {}, "cmc": 0, \
        "mana_cost": "", "type_line": "Land", "oracle_text": "{T}: Add {U}.", "color_identity": ["U", "R"], \
        "keywords": ["Shock"], "legalities": {"modern": "legal", "vintage": "restricted", "pauper": "not_legal", "oldschool": "legal"}}
        """
    private static let reversible = """
        {"id": "rev-1", "name": "Steam Vents // Steam Vents", "lang": "en", "layout": "reversible_card", \
        "released_at": "2024-10-05", "set": "rev", "set_name": "Rev", "collector_number": "1", \
        "rarity": "rare", "finishes": ["foil"], "games": ["paper"], "prices": {}, "card_faces": [\
        {"name": "Steam Vents", "oracle_id": "vents", "type_line": "Land", "oracle_text": "{T}: Add {U}."}, \
        {"name": "Steam Vents", "oracle_id": "vents", "type_line": "Land", "oracle_text": "{T}: Add {U}."}]}
        """
    private static let fire = """
        {"id": "apc-128", "oracle_id": "fire", "name": "Fire // Ice", "lang": "en", "layout": "split", \
        "released_at": "2001-06-04", "set": "apc", "set_name": "Apocalypse", "collector_number": "128", \
        "rarity": "uncommon", "finishes": ["nonfoil"], "games": ["paper"], "prices": {}, "cmc": 4.0, "card_faces": [\
        {"name": "Fire", "mana_cost": "{1}{R}", "type_line": "Instant", "oracle_text": "Burn.", "power": "1"}, \
        {"name": "Ice", "mana_cost": "{1}{U}", "type_line": "Instant", "oracle_text": "Tap.", "flavor_text": "Cold."}]}
        """

    /// Set TCG_BULK_FILE to a downloaded Scryfall file to check speed on the real data.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["TCG_BULK_FILE"] != nil))
    func realDataIsFast() async throws {
        let file = URL(filePath: ProcessInfo.processInfo.environment["TCG_BULK_FILE"]!)
        let clock = ContinuousClock()
        var catalogue: Catalogue!
        let importTime = try await clock.measure {
            catalogue = try await CatalogueStore(folder: folder).replace(with: file, sourceDate: date)
        }
        print("import \(importTime), \(catalogue.info.printingCount) printings")
        for query in ["l", "s", "the", "light bol", "forest", "lea 161", "sld 1", "godzilla", "fire", "zzzz"] {
            var found: [Printing] = []
            let time = try await clock.measure { found = try await catalogue.search(query).printings }
            print(query, time, found.count, found.first.map { "\($0.name) \($0.setCode) \($0.collectorNumber)" } ?? "-")
            #expect(time < .milliseconds(100), "\(query)")
        }
        for set in [nil, "m10", "sld", "plst"] {
            var found: [Printing] = []
            let time = try await clock.measure {
                found = try await catalogue.search("", inSet: set).printings
            }
            print("everything in", set ?? "any set", time, found.count, found.first?.name ?? "-", found.first?.releasedAt ?? "-")
            #expect(time < .milliseconds(100), "\(set ?? "any set")")
        }
        let owned = try await catalogue.search("", inSet: "plst").printings.map(\.id)
        let time = try await clock.measure { _ = try await catalogue.setProgress(owned: owned) }
        print("set progress", time)
        #expect(time < .milliseconds(500))
    }

    /// Set TCG_LIVE_FOLDER to download today's catalogue from Scryfall into that folder.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["TCG_LIVE_FOLDER"] != nil))
    func downloadsFromScryfall() async throws {
        let live = URL(filePath: ProcessInfo.processInfo.environment["TCG_LIVE_FOLDER"]!)
        let fractions = AsyncStream.makeStream(of: Double.self)
        let catalogue = try await CatalogueStore(folder: live)
            .update(using: ScryfallClient(appVersion: "test")) {
                if case .downloading(let fraction) = $0 { fractions.continuation.yield(fraction) }
            }
        fractions.continuation.finish()
        var seen: [Double] = []
        for await fraction in fractions.stream { seen.append(fraction) }
        #expect(seen.contains { $0 > 0 && $0 < 1 })
        #expect(try #require(catalogue).info.printingCount > 100_000)
    }

    // MARK: - Sample data

    private func names(_ catalogue: Catalogue, _ query: String) async throws -> [String] {
        try await catalogue.search(query).printings.map(\.name)
    }

    private func sample(extra: [String] = [], rulings: [String]? = nil) async throws -> Catalogue {
        try await CatalogueStore(folder: folder).replace(
            with: try write(SampleCards.cards + extra, name: "cards.gz"),
            rulings: try rulings.map { try write($0, name: "rulings.gz") }, sourceDate: date)
    }

    private func write(_ lines: [String], name: String) throws -> URL {
        let url = folder.appending(path: name)
        try SampleCards.write(lines, to: url)
        return url
    }
}
