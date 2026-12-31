import Foundation
import Samples
import Testing
@testable import CatalogueKit
@testable import CollectionKit
@testable import TCGCollector

@MainActor @Suite final class FinanceModelTests {
    nonisolated let folder = FileManager.default.temporaryDirectory.appending(path: "tcg-tests-\(UUID())")

    deinit { try? FileManager.default.removeItem(at: folder) }

    @Test func ranksWhatMoved() async throws {
        let file = folder.appending(path: "cards.gz")
        try SampleCards.write(to: file)
        let icons = ["lea": "https://a/lea.svg"]
        let catalogue = try await CatalogueStore(folder: folder).replace(with: file, icons: icons, sourceDate: .now)
        let sets = try await catalogue.sets()
        #expect(sets.first { $0.code == "lea" }?.icon == icons["lea"])
        #expect(sets.first { $0.code == "m10" }?.icon == nil)
        let workspace = try Workspace(
            catalogue: catalogue, store: try CollectionStore(folder: folder), sets: sets, settings: MemorySettings())
        workspace.addCards.text = "lea 161"
        workspace.addCards.submit()
        await workspace.addCards.finishSubmitting()

        let model = workspace.finance
        let history = try PriceHistory(folder: folder)
        workspace.history = history
        await model.refresh()
        #expect(model.hasLoaded && model.days == nil && !model.offersPastPrices)
        workspace.fillHistory = { "No connection" }
        await model.addPastPrices()
        await model.refresh()
        #expect(model.offersPastPrices && model.fillProblem == "No connection")

        try await history.database.write { db in
            for day in [10, 17] {
                try db.execute(sql: "INSERT INTO recorded_day (source, day) VALUES ('scryfall', ?)", arguments: [day])
            }
            // The last isn't in the catalogue.
            for (id, before, now) in [("lea-161", 10_000, 12_000), ("m10-146", 100, 200), ("rav-213", 500, 100),
                                      ("tst-1", 20, 60), ("gone-1", 100, 900)] {
                try db.execute(sql: """
                    INSERT INTO price_series (source_id, finish, currency, source, changes)
                    VALUES (?, 'nonfoil', 'EUR', 'scryfall', ?)
                    """, arguments: [id, PriceHistory.pack(day: 10, cents: before) + PriceHistory.pack(day: 17, cents: now)])
            }
        }
        let before = model.source
        model.pricesChanged()
        #expect(model.source != before)
        await model.refresh()
        #expect(model.rising.map(\.printing.id) == ["lea-161"] && model.falling.isEmpty && model.rising[0].owned == 1)
        model.scope = .all
        await model.refresh()
        #expect(model.rising.map(\.printing.id) == ["m10-146", "lea-161"])
        #expect(model.falling.map(\.printing.id) == ["rav-213"])
        model.rank = .amount
        await model.refresh()
        #expect(model.rising.map(\.printing.id) == ["lea-161", "m10-146"])
        model.minimum = 0
        model.rank = .percentage
        await model.refresh()
        #expect(model.rising.map(\.printing.id) == ["tst-1", "m10-146", "lea-161"])

        workspace.screen = .finance
        model.selection = model.falling[0].id
        workspace.showSelectedDetails()
        #expect(workspace.detail?.printing.id == "rav-213")
        workspace.undo()
        #expect(workspace.addCards.recent.count == 1)
    }
}
