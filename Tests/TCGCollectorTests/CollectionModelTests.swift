import Foundation
import Samples
import Testing
@testable import CatalogueKit
@testable import CollectionKit
@testable import TCGCollector

@MainActor @Suite final class CollectionModelTests {
    nonisolated let folder = FileManager.default.temporaryDirectory.appending(path: "tcg-tests-\(UUID())")

    deinit { try? FileManager.default.removeItem(at: folder) }

    @Test func showsCardsAddedOnTheOtherScreen() async throws {
        let workspace = try await makeWorkspace(["lea 161", "isd 51", "lea 161"])
        let model = workspace.collection
        #expect(model.visible.map(\.name) == ["Delver of Secrets // Insectile Aberration", "Lightning Bolt"])
        #expect(model.totals.cards == 3 && model.totals.printings == 2)
        #expect(model.ownedSets.map(\.code) == ["isd", "lea"])
    }

    @Test func searchesAndFilters() async throws {
        let model = try await makeWorkspace(["lea 161", "isd 51", "atq 85", "dka 20"]).collection
        func shown(_ text: String) -> [String] {
            model.searchText = text
            return model.visible.map(\.entry.card.setCode).sorted()
        }
        #expect(shown("urzas") == ["atq"])
        #expect(shown("seance") == ["dka"])
        #expect(shown("bolt lea") == ["lea"])
        #expect(shown("nothing").isEmpty)
        #expect(shown("").count == 4)

        model.filters.color = .blue
        #expect(model.visible.map(\.entry.card.setCode) == ["isd"])
        model.filters.color = .colourless
        #expect(model.visible.count == 3)
        model.filters.setCode = "lea"
        #expect(model.visible.map(\.name) == ["Lightning Bolt"])
        #expect(model.isFiltered && model.visibleTotals.cards == 1 && model.totals.cards == 4)
        model.showAll()
        #expect(model.visible.count == 4 && !model.isFiltered)
    }

    @Test func sortsBySetThenNumber() async throws {
        let model = try await makeWorkspace(["m10 146", "lea 161", "m10 14"]).collection
        model.sortOrder = [KeyPathComparator(\.setAndNumber, comparator: String.StandardComparator.lexical)]
        #expect(model.visible.map(\.entry.card.collectorNumber) == ["161", "14", "146"])
        model.sortOrder = [KeyPathComparator(\.name)]
        #expect(model.visible.map(\.entry.card.collectorNumber) == ["14", "161", "146"])
    }

    @Test func changesManyAndUndoes() async throws {
        let workspace = try await makeWorkspace(["lea 161", "isd 51", "atq 85"])
        let model = workspace.collection
        model.selectAll()
        model.setCondition("EX")
        #expect(model.items.allSatisfy { $0.entry.details.condition == "EX" })
        #expect(model.selection.count == 3)

        // Only one of them comes in foil.
        model.setFinish("foil")
        #expect(model.items.filter { $0.entry.details.finish == "foil" }.map(\.entry.card.setCode) == ["isd"])
        #expect(model.message?.text.hasPrefix("2 entries have no foil version") == true)

        model.removeSelected()
        #expect(model.items.isEmpty && workspace.session.owned.isEmpty)

        workspace.screen = .collection
        #expect(model.undoName == "Removal")
        workspace.undo()
        workspace.undo()
        workspace.undo()
        #expect(model.items.allSatisfy { $0.entry.details == CopyDetails(finish: "nonfoil", condition: "NM", language: "en") })
        #expect(workspace.session.owned.count == 3 && model.undoName == nil)
    }

    @Test func changesOneCopyAndFollowsJoinedCards() async throws {
        let model = try await makeWorkspace(["isd 51", "isd 51", "isd 51"]).collection
        model.selectAll()
        model.setFinish("foil", copies: 1)
        #expect(model.items.map(\.quantity).sorted() == [1, 2])

        // Making the rest foil joins them again, and they stay selected.
        model.selectAll()
        model.setFinish("foil")
        #expect(model.items.map(\.quantity) == [3])
        #expect(model.selected.count == 1)
        model.setQuantity(0) // removing needs its own button
        #expect(model.items.map(\.quantity) == [3])
        model.setQuantity(4)
        #expect(model.items.map(\.quantity) == [4])
    }

    @Test func neverChangesHiddenCards() async throws {
        let model = try await makeWorkspace(["lea 161", "isd 51"]).collection
        model.selectAll()
        model.searchText = "delver"
        #expect(model.selection.count == 1)
        model.removeSelected()
        #expect(model.items.map(\.name) == ["Lightning Bolt"])
    }

    @Test func savesNotesWhenLeavingThem() async throws {
        let workspace = try await makeWorkspace(["lea 161", "isd 51"])
        let model = workspace.collection
        workspace.screen = .collection
        let bolt = try #require(model.items.first { $0.name == "Lightning Bolt" })
        let other = try #require(model.items.first { $0.id != bolt.id })
        model.select(bolt, .only)
        model.draftNotes("sig", for: bolt)
        model.draftNotes("signed", for: bolt)
        #expect(try workspace.session.entries().allSatisfy(\.notes.isEmpty))
        model.select(other, .only)
        #expect(try workspace.session.entries().map(\.notes) == ["signed", ""])
        model.searchText = "signed"
        #expect(model.visible.map(\.id) == [bolt.id])

        model.draftNotes("quit while typing", for: model.visible[0])
        workspace.prepareToQuit()
        #expect(try workspace.session.entries().first?.notes == "quit while typing")
    }

    @Test func selectsRangesAndSingles() async throws {
        let model = try await makeWorkspace(["lea 161", "isd 51", "atq 85", "dka 20"]).collection
        let items = model.visible
        model.select(items[1], .only)
        model.select(items[3], .range)
        #expect(model.selection == Set(items[1...3].map(\.id)))
        model.select(items[2], .toggle)
        #expect(model.selection == [items[1].id, items[3].id])
    }

    @Test func addsUpValueAndCountsMissingPrices() async throws {
        let workspace = try await makeWorkspace(["lea 161", "lea 161", "isd 51"])
        let model = workspace.collection
        #expect(model.totals.value == 2 * 37546 && model.totals.unpriced == 1)
        model.sortOrder = [KeyPathComparator(\.priceRank, order: .reverse)]
        #expect(model.visible.map(\.price) == [37546, nil])

        workspace.session.currency = .dollar
        await model.refresh()
        #expect(model.totals.value == 2 * 63000)
        // There's no foil price, so a foil copy isn't given the nonfoil one.
        #expect(Currency.dollar.format(nil) == "No price")
    }

    @Test func showsDetailsOfTheSelectedCard() async throws {
        let workspace = try await makeWorkspace(["lea 161"])
        workspace.showSelectedDetails()
        #expect(workspace.detail == nil) // nothing selected on the add screen
        workspace.screen = .collection
        workspace.collection.selectAll()
        workspace.showSelectedDetails()
        let detail = try #require(workspace.detail)
        await detail.load()
        #expect(detail.current?.printing.setCode == "lea" && detail.printings.count == 2)
        #expect(detail.entries.map(\.quantity) == [1] && detail.ownedOfAll == 1)
        #expect(detail.current.map(detail.priceSummary) == Currency.euro.format(37546) as String)
        detail.selection = "m10-146"
        #expect(detail.printing.setCode == "m10" && detail.entries.isEmpty)
        #expect(detail.current.map(detail.priceSummary) == "No price")
    }

    @Test func addScreenFollowsCollectionChanges() async throws {
        let workspace = try await makeWorkspace(["lea 161", "isd 51"])
        let model = workspace.collection
        model.select(try #require(model.items.first { $0.name == "Lightning Bolt" }), .only)
        model.removeSelected()
        model.selectAll()
        model.setCondition("GD")
        workspace.addCards.refreshRecent()
        #expect(workspace.addCards.recent.map(\.details.condition) == ["GD"])
        workspace.addCards.undoLast()
        #expect(try workspace.session.entries().isEmpty)
    }

    /// A workspace with these cards added, shown on the collection screen.
    private func makeWorkspace(_ cards: [String]) async throws -> Workspace {
        let store = CatalogueStore(folder: folder)
        let download = folder.appending(path: "cards.gz")
        try SampleCards.write(to: download)
        let catalogue = try await store.replace(with: download, sourceDate: .now)
        let workspace = try Workspace(
            catalogue: catalogue, store: try CollectionStore(folder: folder),
            sets: try await catalogue.sets(), settings: MemorySettings())
        for card in cards {
            workspace.addCards.text = card
            workspace.addCards.submit()
        }
        await workspace.addCards.finishSubmitting()
        await workspace.collection.refresh()
        #expect(workspace.collection.totals.cards == cards.count)
        return workspace
    }
}
