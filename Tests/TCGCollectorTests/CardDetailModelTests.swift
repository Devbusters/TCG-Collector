import Foundation
import Samples
import Testing
@testable import CatalogueKit
@testable import CollectionKit
@testable import TCGCollector

@MainActor @Suite final class CardDetailModelTests {
    nonisolated let folder = FileManager.default.temporaryDirectory.appending(path: "tcg-tests-\(UUID())")

    deinit { try? FileManager.default.removeItem(at: folder) }

    @Test func offersPastPricesUntilTheyAreAdded() async throws {
        let file = folder.appending(path: "cards.gz")
        try SampleCards.write(to: file)
        let catalogue = try await CatalogueStore(folder: folder).replace(with: file, sourceDate: .now)
        let history = try PriceHistory(folder: folder)
        try await history.record(catalogue)
        let session = try CollectionSession(
            store: try CollectionStore(folder: folder), settings: MemorySettings())
        let printing = try #require(try await catalogue.printings(withIDs: ["lea-161"]).first)

        let without = CardDetailModel(printing: printing, catalogue: catalogue, history: history, session: session)
        await without.loadPrinting()
        #expect(!without.offersPastPrices)

        var problem: String? = "No connection"
        let model = CardDetailModel(
            printing: printing, catalogue: catalogue, history: history, session: session
        ) {
            if problem == nil {
                try? await history.database.write {
                    try $0.execute(sql: "INSERT INTO recorded_day (source, day) VALUES ('mtgjson', 2000)")
                }
            }
            return problem
        }
        await model.loadPrinting()
        #expect(model.offersPastPrices && model.fillProblem == nil)
        await model.addPastPrices()
        #expect(model.offersPastPrices && model.fillProblem == "No connection" && !model.isFilling)
        problem = nil
        await model.addPastPrices()
        #expect(!model.offersPastPrices && model.fillProblem == nil)
    }
}
