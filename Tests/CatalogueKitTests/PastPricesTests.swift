import Compression
import Foundation
import Samples
import Testing
@testable import CatalogueKit

@Suite final class PastPricesTests {
    let folder = FileManager.default.temporaryDirectory.appending(path: "tcg-tests-\(UUID())")
    private let card = PriceIDs.id(ofPrinting: "lea-161", side: "a")

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    // MARK: - Reading the file

    @Test func readsOnlyTheShopsScryfallUses() throws {
        let file = try write(#"""
            {"meta": {"date": "2026-12-30", "version": "5 \"{,:}\\"}, "data": {
              "\#(UUID())": {"paper": {"cardmarket": {"retail": {"normal": {"2026-12-29": 9}}, "currency": "EUR"}}},
              "\#(card.uuidString.lowercased())": {
                "mtgo": {"cardhoarder": {"retail": {"normal": {"2026-12-29": 0.02}}, "currency": "USD"}},
                "paper": {
                  "cardkingdom": {"retail": {"normal": {"2026-12-29": 8}}, "currency": "USD"},
                  "cardmarket": {"buylist": {"normal": {"2026-12-29": 7}},
                    "retail": {"foil": {"2026-12-29": 12}, "etched": {},
                               "normal": {"2026-12-30": 0.5, "2026-12-28": 1.25, "2026-12-29": null}},
                    "currency": "EUR"},
                  "tcgplayer": {"currency": "USD",
                    "retail": {"normal": {"2026-12-28": 0.29, "2026-12-29": 1e-05, "2026-12-30": 1234.567}}}
                }}}}
            """#)
        let past = try PastPrices(file, places: [card: 4])
        #expect(past.series == [
            .init(printing: 4, finish: 0, currency: 0): [.init(day: 2553, cents: 125), .init(day: 2555, cents: 50)],
            .init(printing: 4, finish: 1, currency: 0): [.init(day: 2554, cents: 1200)],
            .init(printing: 4, finish: 0, currency: 1): [
                .init(day: 2553, cents: 29), .init(day: 2554, cents: 0), .init(day: 2555, cents: 123_457),
            ],
        ])
    }

    /// The file comes in pieces of a megabyte, which can end anywhere.
    @Test func readsAcrossPieces() throws {
        let ids = (0..<12_000).map { _ in UUID() }
        let days = ["2028-02-28", "2028-02-29", "2028-03-01"]
        let json = #"{"data":{"# + ids.enumerated().map { index, id in
            let prices = days.enumerated().map { "\"\($1)\":\(index).\($0)5" }.joined(separator: ",")
            return "\"\(id)\":{\"paper\":{" + [("cardmarket", "EUR"), ("tcgplayer", "USD")].map {
                "\"\($0)\":{\"retail\":{\"foil\":{\(prices)}},\"currency\":\"\($1)\"}"
            }.joined(separator: ",") + "}}"
        }.joined(separator: ",") + "}}"
        #expect(json.utf8.count > 2 << 20)
        let past = try PastPrices(
            write(json), places: Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($1, $0) }))
        #expect(past.days.count == 3 && past.days[2] - past.days[0] == 2)
        #expect(past.series.count == 24_000)
        #expect(past.series.allSatisfy { key, prices in
            prices.map(\.cents) == [5, 15, 25].map { key.printing * 100 + $0 }
        })
    }

    @Test func refusesAFileItCantTrust() throws {
        let good = json([1: 100, 2: 200])
        let places = [card: 0, PriceIDs.id(ofPrinting: "m10-146", side: "a"): 1]
        #expect(throws: Never.self) { try PastPrices(write(good), places: places) }
        // Another currency, nothing known, cut off, and not what it should be.
        for bad in [good.replacing("\"EUR\"", with: "\"GBP\""), good.replacing("paper", with: "other"),
                    String(good.dropLast(3)), "{}", "}", "<html></html>"] {
            #expect(throws: CatalogueError.self) { try PastPrices(write(bad), places: places) }
        }
        let file = try write(good)
        try Data(contentsOf: file).dropLast(20).write(to: file)
        #expect(throws: CatalogueError.self) { try PastPrices(file, places: places) }
        try Data("not packed".utf8).write(to: file)
        #expect(throws: CatalogueError.self) { try PastPrices(file, places: places) }
    }

    @Test func skipsDaysAShopWasHardlyRead() throws {
        let ids = (0..<10).map { _ in UUID() }
        let cards = ids.enumerated().map { index, id in
            let euros = index < 4 ? #""2026-12-29":1,"2026-12-30":1"# : #""2026-12-30":1"#
            return """
                "\(id)":{"paper":{"cardmarket":{"retail":{"normal":{"2026-12-28":1,\(euros)}},"currency":"EUR"},
                "tcgplayer":{"retail":{"normal":{"2026-12-28":1,"2026-12-29":1,"2026-12-30":1}},"currency":"USD"}}}
                """
        }
        let past = try PastPrices(
            write(#"{"data":{"# + cards.joined(separator: ",") + "}}"),
            places: Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($1, $0) }))
        #expect(past.days == [2553, 2555])
    }

    // MARK: - Finding the printing

    @Test func findsPrintingsByTableOrRule() throws {
        let (old, new, gone) = (UUID(), UUID(), UUID())
        let (front, back) = (UUID(), UUID())
        let table = folder.appending(path: "ids")
        try PriceIDs.makeTable(from: Data("""
            {"\(old)": {"a": "\(front)", "b": "\(back)"}, "\(gone)": {"a": "\(UUID())"}}
            """.utf8)).write(to: table)
        let places = try PriceIDs(table: table)
            .places(of: [new.uuidString.lowercased(), old.uuidString.lowercased()])
        #expect(places[front] == 1 && places[back] == 1 && places.count == 4)
        #expect(places[PriceIDs.id(ofPrinting: new.uuidString.lowercased(), side: "b")] == 0)
        // From Python's uuid5(NAMESPACE_DNS, "python.org").
        #expect(PriceIDs.id(ofPrinting: "python.or", side: "g")
            == UUID(uuidString: "886313e1-3b8a-5372-9b90-0c9aee199e5d"))
        try Data().write(to: table)
        #expect(throws: CatalogueError.self) { try PriceIDs(table: table) }
    }

    // MARK: - Filling the history

    @Test func fillsOnlyMissingDays() async throws {
        let history = try PriceHistory(folder: folder)
        #expect(try await history.hasMissingDays(now: date(8)))
        #expect(try await !history.isFilled())
        try await history.record(try await catalogue(day: 5, euros: "9.00"))
        try await history.record(try await catalogue(day: 7, euros: "8.00"))

        // Day 3 isn't there. Days 5 and 7 are, with other prices.
        let added = try await fill(history, [1: 100, 2: 100, 4: 300, 5: 1, 6: 400, 7: 2])
        #expect(added == 4)
        #expect(try await history.isFilled())
        #expect(try await history.recordedDays() == [1, 2, 4, 5, 6, 7].map(date))
        #expect(try await euros(history) == [
            .init(date: date(1), cents: 100), .init(date: date(4), cents: 300), .init(date: date(5), cents: 900),
            .init(date: date(6), cents: 400), .init(date: date(7), cents: 800),
        ])
        #expect(try await history.summary() == .init(days: 6, first: date(1), last: date(7)))
        // What was asked for isn't asked for again, though day 3 is still missing.
        #expect(try await !history.hasMissingDays(now: date(8)))
        #expect(try await fill(history, [1: 5, 2: 5, 4: 5, 7: 5]) == 0)
        #expect(try await euros(history).map(\.cents) == [100, 300, 900, 400, 800])
    }

    @Test func fillsAgainAfterABreak() async throws {
        let history = try PriceHistory(folder: folder)
        try await fill(history, [1: 100, 2: 200])
        try await history.record(try await catalogue(day: 6, euros: "6.00"))
        #expect(try await history.hasMissingDays(now: date(7)))
        // The card has no price on days 3 to 5, but another card does.
        #expect(try await fill(history, [1: 7, 2: 7, 6: 7], others: Array(1...6)) == 3)
        #expect(try await euros(history) == [
            .init(date: date(1), cents: 100), .init(date: date(2), cents: 200),
            .init(date: date(3), cents: nil), .init(date: date(6), cents: 600),
        ])
        // A card that's gone from the file altogether has no price either.
        #expect(try await fill(history, [:], others: Array(1...8)) == 2)
        #expect(try await euros(history).map(\.cents) == [100, 200, nil, 600, nil])
        #expect(try await !history.hasMissingDays(now: date(9)))
        #expect(try await history.hasMissingDays(now: date(10)))
    }

    @Test func updatesEveryDayNeedNoFilling() async throws {
        let history = try PriceHistory(folder: folder)
        try await fill(history, [1: 100])
        for day in 2...4 { try await history.record(try await catalogue(day: day, euros: "1.00")) }
        #expect(try await !history.hasMissingDays(now: date(5)))
        #expect(try await !history.hasMissingDays(now: date(4)))
        #expect(try await history.hasMissingDays(now: date(6)))
    }

    @Test func aBadFileChangesNothing() async throws {
        let history = try PriceHistory(folder: folder)
        try await history.record(try await catalogue(day: 5, euros: "9.00"))
        let file = try write(String(json([1: 100]).dropLast(2)))
        await #expect(throws: CatalogueError.self) {
            try await history.fill(from: file, ids: self.ids(), catalogue: self.current())
        }
        #expect(try await history.recordedDays() == [date(5)])
        #expect(try await !history.isFilled())
    }

    /// Compares with doing it the simple way, one day at a time.
    @Test func combinesAnyDays() {
        var random = SystemRandomNumberGenerator()
        for _ in 0..<3_000 {
            var (old, new): ([Int], [Int]) = ([], [])
            var known: [Int: Int] = [:]
            var (changes, prices): ([(day: Int, cents: Int?)], [PastPrices.Price]) = ([], [])
            for day in 0..<Int.random(in: 0...14, using: &random) {
                let cents = [nil, 1, 2].randomElement(using: &random)!
                switch Int.random(in: 0..<4, using: &random) {
                case 0:
                    old.append(day)
                    if (changes.last?.cents ?? nil) != cents { changes.append((day, cents)) }
                    known[day] = cents
                case 1:
                    new.append(day)
                    if let cents { prices.append(.init(day: Int32(day), cents: Int32(cents))) }
                    known[day] = cents
                case 2: prices.append(.init(day: Int32(day), cents: 9)) // a day that isn't wanted
                default: break
                }
            }
            let result = PriceHistory.unpackDays(PriceHistory.combine(changes, on: old, with: prices, on: new))
            for day in old + new {
                #expect(result.last { $0.day <= day }?.cents == known[day])
            }
            #expect(zip([(day: -1, cents: nil)] + result, result).allSatisfy { $0.cents != $1.cents })
        }
    }

    // MARK: - Samples

    private func date(_ day: Int) -> Date { PriceHistory.date(of: 2500 + day) }

    private func euros(_ history: PriceHistory) async throws -> [PriceHistory.Change] {
        try #require(try await history.series(ofPrinting: "lea-161").first { $0.currency == "EUR" }).changes
    }

    private func ids() throws -> PriceIDs {
        let table = folder.appending(path: "ids")
        try PriceIDs.makeTable(from: Data("{\"\(UUID())\": {\"a\": \"\(UUID())\"}}".utf8)).write(to: table)
        return try PriceIDs(table: table)
    }

    private func current() async throws -> Catalogue {
        if let catalogue = CatalogueStore(folder: folder).open() { return catalogue }
        return try await catalogue(day: 0, euros: "1.00")
    }

    @discardableResult
    private func fill(_ history: PriceHistory, _ cents: [Int: Int], others: [Int]? = nil) async throws -> Int {
        try await history.fill(from: write(json(cents, others: others)), ids: ids(), catalogue: current())
    }

    /// - Parameters:
    ///   - cents: the card's price in euros on each day.
    ///   - others: the days other cards have prices. The same days if nil.
    private func json(_ cents: [Int: Int], others: [Int]? = nil) -> String {
        func list(_ prices: [Int: Int]) -> String {
            prices.sorted { $0.key < $1.key }.map {
                "\"\(date($0).formatted(.iso8601.year().month().day()))\":\(Double($1) / 100)"
            }.joined(separator: ",")
        }
        let days = others ?? Array(cents.keys)
        let other = list(Dictionary(uniqueKeysWithValues: days.map { ($0, 100) }))
        func paper(_ euros: String, _ dollars: String) -> String {
            """
            {"paper":{"cardmarket":{"retail":{"normal":{\(euros)}},"currency":"EUR"},
            "tcgplayer":{"retail":{"normal":{\(dollars)}},"currency":"USD"}}}
            """
        }
        // Other printings of the samples, so that most cards have a price on every day.
        let rest = ["m10-146", "rav-213", "dka-20"].map {
            "\"\(PriceIDs.id(ofPrinting: $0, side: "a"))\":\(paper(other, other))"
        }
        return "{\"data\":{\"\(card)\":\(paper(list(cents), ""))," + rest.joined(separator: ",") + "}}"
    }

    private func write(_ json: String) throws -> URL {
        let file = folder.appending(path: "prices-\(UUID()).xz")
        try (Data(json.utf8) as NSData).compressed(using: .lzma).write(to: file)
        return file
    }

    private func catalogue(day: Int, euros: String) async throws -> Catalogue {
        let file = folder.appending(path: "cards.gz")
        try SampleCards.write(
            SampleCards.cards.map { $0.replacing("\"375.46\"", with: "\"\(euros)\"") }, to: file)
        return try await CatalogueStore(folder: folder)
            .replace(with: file, sourceDate: date(day).addingTimeInterval(36_000))
    }
}
