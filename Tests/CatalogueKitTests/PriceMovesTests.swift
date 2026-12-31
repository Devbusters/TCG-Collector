import Foundation
import GRDB
import Testing
@testable import CatalogueKit

@Suite final class PriceMovesTests {
    let folder = FileManager.default.temporaryDirectory.appending(path: "tcg-tests-\(UUID())")

    deinit { try? FileManager.default.removeItem(at: folder) }

    @Test func comparesTwoDays() async throws {
        let history = try history(
            days: ["scryfall": [1, 2, 5, 8]],
            series: [("up", "scryfall", [(1, 100), (5, 150), (8, 200)]), ("same", "scryfall", [(1, 50)]),
                     ("back", "scryfall", [(1, 100), (2, 300), (8, 100)]), ("new", "scryfall", [(8, 900)]),
                     ("gone", "scryfall", [(1, 900), (8, nil)]), ("standin", "scryfall", [(1, 15432), (8, 2)])])
        func moves(_ span: Int) async throws -> [String]? {
            try await history.moves(over: span, currency: "EUR")?.moves.map { "\($0.printingID) \($0.before) \($0.now)" }
        }
        #expect(try await moves(3) == ["up 150 200", "back 300 100"].sorted())
        // Four days before wasn't recorded, so the one before that counts.
        #expect(try await history.moves(over: 4, currency: "EUR")?.from == PriceHistory.date(of: 2))
        #expect(try await moves(4) == ["back 300 100", "up 100 200"])
        #expect(try await moves(90) == ["up 100 200"])
        #expect(try await history.moves(over: 90, currency: "USD")?.moves == [])
    }

    @Test func ignoresCardsTheSourcesDisagreeOn() async throws {
        let history = try history(
            days: ["mtgjson": [1, 2, 3], "scryfall": [3, 4]],
            series: [("good", "mtgjson", [(1, 100), (3, 200)]), ("good", "scryfall", [(3, 205), (4, 250)]),
                     ("bad", "mtgjson", [(1, 30)]), ("bad", "scryfall", [(3, 613)]),
                     ("half", "mtgjson", [(1, 30)])])
        let moves = try #require(try await history.moves(over: 3, currency: "EUR"))
        #expect(moves.moves == [PriceMove(printingID: "good", finish: "nonfoil", before: 100, now: 250)])
        // Both days from the same source need no check.
        #expect(try await history.moves(over: 1, currency: "EUR")?.moves.map(\.printingID) == ["good"])
    }

    @Test func needsTwoDays() async throws {
        #expect(try await history(days: [:], series: []).moves(over: 7, currency: "EUR") == nil)
        #expect(try await history(days: ["scryfall": [1]], series: []).moves(over: 7, currency: "EUR") == nil)
    }

    @Test func readsOneDayLikeUnpackingAll() {
        var data = Data()
        for (day, cents) in [(3, 5), (4, nil), (300, 70_000), (301, 0)] as [(Int, Int?)] {
            data.append(PriceHistory.pack(day: day, cents: cents))
        }
        for day in [0, 2, 3, 4, 5, 299, 300, 301, 999] {
            #expect(PriceHistory.price(on: day, in: data)
                == PriceHistory.unpackDays(data).last { $0.day <= day }?.cents)
        }
        #expect(PriceHistory.price(on: 5, in: Data()) == nil)
    }

    @Test func readsSetSymbols() throws {
        let icons = try ScryfallClient.decodeSetIcons(Data("""
            {"data": [{"code": "lea", "icon_svg_uri": "https://a/lea.svg?123", "name": "x"}]}
            """.utf8))
        #expect(icons == ["lea": "https://a/lea.svg"])
        #expect(PrintingImage(grid: "https://c/grid/front/a.webp?1", display: "").art == "https://c/art/front/a.webp?1")
        #expect(PrintingImage(grid: "https://c/normal/front/a.jpg", display: "").art == nil)
    }

    private func history(
        days: [String: [Int]], series: [(id: String, source: String, changes: [(Int, Int?)])]
    ) throws -> PriceHistory {
        try? FileManager.default.removeItem(at: folder)
        let history = try PriceHistory(folder: folder)
        try history.database.write { db in
            for (source, days) in days {
                for day in days {
                    try db.execute(sql: "INSERT INTO recorded_day (source, day) VALUES (?, ?)", arguments: [source, day])
                }
            }
            for item in series {
                let changes = item.changes.reduce(into: Data()) { $0.append(PriceHistory.pack(day: $1.0, cents: $1.1)) }
                try db.execute(sql: """
                    INSERT INTO price_series (source_id, finish, currency, source, changes)
                    VALUES (?, 'nonfoil', 'EUR', ?, ?)
                    """, arguments: [item.id, item.source, changes])
            }
        }
        return history
    }
}
