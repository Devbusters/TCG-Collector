import Foundation
import Samples
import Testing
@testable import CatalogueKit

@Suite final class PriceHistoryTests {
    let folder = FileManager.default.temporaryDirectory.appending(path: "tcg-tests-\(UUID())")

    deinit { try? FileManager.default.removeItem(at: folder) }

    @Test func savesOnlyChanges() async throws {
        let history = try PriceHistory(folder: folder)
        #expect(try await history.summary() == nil)
        for (day, euros) in [(1, "3.75"), (2, "3.75"), (5, "4.10"), (6, nil), (7, nil), (9, "0.00")] {
            try await history.record(try await catalogue(day: day, euros: euros))
        }
        #expect(try await history.series(ofPrinting: "lea-161") == [
            .init(finish: "nonfoil", currency: "EUR", changes: [
                .init(date: date(1), cents: 375), .init(date: date(5), cents: 410),
                .init(date: date(6), cents: nil), .init(date: date(9), cents: 0),
            ]),
            .init(finish: "nonfoil", currency: "USD", changes: [.init(date: date(1), cents: 63000)]),
        ])
        #expect(try await history.summary() == .init(days: 6, first: date(1), last: date(9)))
        #expect(try await history.series(ofPrinting: "gone").isEmpty)
        #expect(try await history.recordedDays() == [1, 2, 5, 6, 7, 9].map(date))
    }

    @Test func recordsEachDayOnceAndNeverGoesBack() async throws {
        let history = try PriceHistory(folder: folder)
        for (day, euros) in [(3, "1.00"), (3, "2.00"), (2, "3.00")] {
            try await history.record(try await catalogue(day: day, euros: euros))
        }
        let euro = try #require(try await history.series(ofPrinting: "lea-161").first)
        #expect(euro.changes == [.init(date: date(3), cents: 100)])
        #expect(try await history.summary()?.days == 1)
    }

    @Test func outlivesTheCatalogue() async throws {
        try await PriceHistory(folder: folder).record(try await catalogue(day: 1, euros: "1.00"))
        try FileManager.default.removeItem(at: folder.appending(path: "catalogue.sqlite"))
        let history = try PriceHistory(folder: folder)
        try await history.record(try await catalogue(day: 400, euros: "2.00"))
        let euro = try #require(try await history.series(ofPrinting: "lea-161").first)
        #expect(euro.changes.map(\.cents) == [100, 200])
    }

    @Test func leavesAnUnreadableFileAlone() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "prices.sqlite")
        let damaged = Data(repeating: 7, count: 5000)
        try damaged.write(to: file)
        #expect(throws: (any Error).self) { try PriceHistory(folder: folder) }
        #expect(try Data(contentsOf: file) == damaged)
    }

    @Test func packsAnyPrice() {
        for (day, cents) in [(0, 0), (1, nil), (2555, 5_000_000), (65_535, 4_000_000_000)] as [(Int, Int?)] {
            let packed = PriceHistory.pack(day: day, cents: cents)
            #expect(packed.count == 6)
            #expect(PriceHistory.unpack(packed) == [.init(date: PriceHistory.date(of: day), cents: cents)])
        }
        // Late in the evening UTC is still the same day.
        #expect(PriceHistory.day(of: date(3).addingTimeInterval(86_399)) == PriceHistory.day(of: date(3)))
    }

    /// Set TCG_FOLDER to a folder with a copy of a real catalogue.sqlite to check speed on it.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["TCG_FOLDER"] != nil))
    func realDataIsFast() async throws {
        let folder = URL(filePath: ProcessInfo.processInfo.environment["TCG_FOLDER"]!)
        let catalogue = try #require(CatalogueStore(folder: folder).open())
        let history = try PriceHistory(folder: folder)
        let time = try await ContinuousClock().measure { try await history.record(catalogue) }
        let size = try Data(contentsOf: history.file, options: .mappedIfSafe).count
        print("recorded in \(time), \(size / 1_000_000) MB,", try await history.summary() as Any)
        #expect(time < .seconds(20))
    }

    private func date(_ day: Int) -> Date { PriceHistory.date(of: 2500 + day) }

    private func catalogue(day: Int, euros: String?) async throws -> Catalogue {
        let price = euros.map { "\"\($0)\"" } ?? "null"
        let cards = SampleCards.cards.map { $0.replacing("\"375.46\"", with: price) }
        let file = folder.appending(path: "cards.gz")
        try SampleCards.write(cards, to: file)
        return try await CatalogueStore(folder: folder)
            .replace(with: file, sourceDate: date(day).addingTimeInterval(36_000))
    }
}
