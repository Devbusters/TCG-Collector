import CollectionKit
import Foundation
import Samples
import Testing
@testable import CatalogueKit
@testable import TCGCollector

@MainActor @Suite struct PriceChartTests {
    private func day(_ number: Int) -> Date { PriceHistory.date(of: 2500 + number) }

    private func chart(
        _ changes: [(Int, Int?)], days: [Int], paid: [PriceChart.Line] = []
    ) -> PriceChart {
        PriceChart(
            series: [
                .init(finish: "nonfoil", currency: "EUR",
                      changes: changes.map { .init(date: day($0.0), cents: $0.1) }),
                .init(finish: "nonfoil", currency: "USD", changes: [.init(date: day(1), cents: 9999)]),
            ],
            days: days.map(day), paid: paid, currency: "EUR", game: .magic)
    }

    @Test func drawsOnlyWhereTheLineBends() {
        let chart = chart([(1, 100), (5, 200)], days: Array(1...8))
        #expect(chart.points.map(\.date) == [1, 4, 5, 8].map(day))
        #expect(chart.points.map(\.cents) == [100, 100, 200, 200])
        #expect(Set(chart.points.map(\.stretch)).count == 1 && chart.lonePoints.isEmpty)
        #expect(chart.price("nonfoil", on: day(3)) == 100 && chart.isWorthDrawing)
    }

    @Test func breaksWhereDaysAreMissing() {
        // Day 3 wasn't recorded, there was no price on day 6, and day 9 is on its own.
        let chart = chart([(1, 100), (6, nil), (7, 300)], days: [1, 2, 4, 5, 6, 7, 9])
        #expect(chart.points.map(\.date) == [1, 2, 4, 5, 7, 9].map(day))
        #expect(Dictionary(grouping: chart.points, by: \.stretch).values.map(\.count).sorted() == [1, 1, 2, 2])
        #expect(chart.lonePoints.map(\.date) == [7, 9].map(day))
        #expect(chart.price("nonfoil", on: day(6)) == nil && chart.price("nonfoil", on: day(3)) == nil)
        #expect(chart.day(nearest: day(3).addingTimeInterval(-3600)) == day(2))
    }

    @Test func fitsThePricePaid() {
        let chart = chart([(1, 100)], days: [1, 2], paid: [.init(finish: "nonfoil", cents: 500)])
        #expect(chart.range.contains(100) && chart.range.contains(500) && chart.range.lowerBound >= 0)
        #expect(chart.finishes == ["nonfoil"])
    }

    @Test func needsTwoDays() {
        #expect(!chart([(1, 100)], days: [1]).isWorthDrawing)
        #expect(!chart([], days: [1, 2]).isWorthDrawing)
    }

    @Test func showsWhatTheOpenPrintingCost() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "tcg-tests-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        let download = folder.appending(path: "cards.gz")
        try SampleCards.write(to: download)
        let catalogue = try await CatalogueStore(folder: folder).replace(with: download, sourceDate: .now)
        let settings = MemorySettings()
        let workspace = try Workspace(
            catalogue: catalogue, store: try CollectionStore(folder: folder),
            sets: try await catalogue.sets(), settings: settings)
        let bolt = try #require(try await catalogue.search("lea 161").printings.first)
        let card = CardReference(
            game: "magic", source: "scryfall", sourceID: bolt.id, name: bolt.name, setCode: bolt.setCode,
            setName: bolt.setName, collectorNumber: bolt.collectorNumber)
        try workspace.session.save { store in
            for (condition, paid) in [("NM", Paid(cents: 500, currency: "EUR")), ("EX", Paid(cents: 500, currency: "EUR")),
                                      ("NM", Paid(cents: 700, currency: "USD")), ("NM", nil)] {
                try store.add(card, CopyDetails(finish: "nonfoil", condition: condition, language: "en", paid: paid))
            }
        }
        workspace.history = try PriceHistory(folder: folder)
        try await workspace.history?.record(catalogue)
        workspace.showDetails(of: bolt)
        let detail = try #require(workspace.detail)
        #expect(detail.chart == nil && detail.entries.count == 4)
        await detail.loadHistory()
        #expect(detail.chart?.paid == [.init(finish: "nonfoil", cents: 500)])
        #expect(detail.chart?.points.map(\.cents) == [37546])

        // The card size is shared, stays within its limits and is remembered.
        #expect(workspace.session.cardWidth == CardSize.usual)
        workspace.session.zoom(by: 10_000)
        #expect(workspace.session.cardWidth == CardSize.range.upperBound)
        let next = try CollectionSession(store: try CollectionStore(folder: folder), settings: settings)
        #expect(next.cardWidth == CardSize.range.upperBound)
    }

    @Test func fitsCardsToTheWindow() {
        #expect(CardSize.count(150, in: 680) == 4 && CardSize.count(450, in: 300) == 1)
    }
}
