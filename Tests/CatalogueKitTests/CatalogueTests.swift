import Foundation
import Testing
import zlib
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
        #expect(try await names(catalogue, "  ").isEmpty)
    }

    @Test func putsExactNameThenMostPlayedFirst() async throws {
        let catalogue = try await sample()
        #expect(try await names(catalogue, "helix").first == "Helix")
        #expect(try await names(catalogue, "li").first == "Lightning Bolt")
    }

    @Test func newestPrintingFirst() async throws {
        let found = try await sample().search("lightning bolt")
        #expect(found.map(\.setCode) == ["m10", "lea"])
    }

    @Test func findsBySetAndNumber() async throws {
        let catalogue = try await sample()
        #expect(try await names(catalogue, "lea 161") == ["Lightning Bolt"])
        #expect(try await names(catalogue, "LEA 0161") == ["Lightning Bolt"])
        #expect(try await catalogue.search("m10 14").map(\.collectorNumber) == ["14", "146"])
        #expect(try await names(catalogue, "lea %").isEmpty)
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
        let delver = try #require(try await catalogue.search("insectile").first)
        #expect(delver.images.map(\.grid) == ["front-grid", "back-grid"])
        #expect(delver.finishes == ["nonfoil", "foil"])
        #expect(try await names(catalogue, "digital").isEmpty)
        #expect(catalogue.info == CatalogueInfo(printingCount: 9, sourceDate: date))
    }

    @Test func readsPricesInCents() throws {
        let card = try JSONDecoder().decode(ScryfallCard.self, from: Data(Self.cards[0].utf8))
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
        let cut = try write(Self.cards, name: "cut.gz")
        try Data(contentsOf: cut).dropLast(200).write(to: cut)
        await #expect(throws: CatalogueError.unreadableDownload) {
            try await store.replace(with: cut, sourceDate: date)
        }

        let current = try #require(store.open())
        #expect(current.info.printingCount == 9)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path)
            .filter { $0.hasPrefix("catalogue") } == ["catalogue.sqlite"])
    }

    @Test func readsBulkFileDetails() throws {
        let json = #"{"updated_at": "2026-12-30T10:06:35.128+00:00", "jsonl_download_uri": "https://example.com/a.gz"}"#
        let file = try ScryfallClient.decodeBulkFile(Data(json.utf8))
        #expect(file.url.absoluteString == "https://example.com/a.gz")
        #expect(abs(file.updatedAt.timeIntervalSince1970 - 1_798_625_195.128) < 0.01)
    }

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
            let time = try await clock.measure { found = try await catalogue.search(query) }
            print(query, time, found.count, found.first.map { "\($0.name) \($0.setCode) \($0.collectorNumber)" } ?? "-")
            #expect(time < .milliseconds(100), "\(query)")
        }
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
        #expect(catalogue.info.printingCount > 100_000)
    }

    // MARK: - Sample data

    private func names(_ catalogue: Catalogue, _ query: String) async throws -> [String] {
        try await catalogue.search(query).map(\.name)
    }

    private func sample() async throws -> Catalogue {
        try await CatalogueStore(folder: folder)
            .replace(with: try write(Self.cards, name: "cards.gz"), sourceDate: date)
    }

    private func write(_ lines: [String], name: String) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: name)
        let file = try #require(gzopen(url.path, "wb"))
        for line in lines { gzputs(file, line + "\n") }
        gzclose(file)
        return url
    }

    private static let cards = [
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
