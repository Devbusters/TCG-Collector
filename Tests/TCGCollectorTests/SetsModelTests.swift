import Foundation
import Samples
import Testing
@testable import CatalogueKit
@testable import CollectionKit
@testable import TCGCollector

@MainActor @Suite final class SetsModelTests {
    nonisolated let folder = FileManager.default.temporaryDirectory.appending(path: "tcg-tests-\(UUID())")

    deinit { try? FileManager.default.removeItem(at: folder) }

    @Test func listsAndSortsSets() async throws {
        let sets = try await makeWorkspace(["m10 146", "lea 161", "lea 161"]).sets
        #expect(sets.visibleSets.count == 8) // every set, until the empty ones are hidden
        sets.hidesEmptySets = true
        #expect(sets.visibleSets.map(\.id) == ["m10", "lea"])
        #expect(sets.visibleSets.map(sets.count) == [SetsModel.Count(owned: 1, total: 3), SetsModel.Count(owned: 1, total: 1)])
        sets.countsUniqueCards = true
        #expect(sets.visibleSets.map(sets.count) == [SetsModel.Count(owned: 1, total: 2), SetsModel.Count(owned: 1, total: 1)])
        sets.sort = .complete
        #expect(sets.visibleSets.map(\.id) == ["lea", "m10"])
        sets.hidesEmptySets = false
        sets.searchText = "M1"
        #expect(sets.visibleSets.map(\.id) == ["m10"])
    }

    @Test func showsWhatIsMissing() async throws {
        let workspace = try await makeWorkspace(["m10 147"])
        let sets = workspace.sets
        sets.open(try #require(sets.visibleSets.first { $0.id == "m10" }).set)
        await sets.refresh()
        func numbers(_ show: SetsModel.Show) -> [String] {
            sets.show = show
            return sets.cards.map(\.collectorNumber)
        }
        #expect(numbers(.all) == ["14", "146", "147"])
        #expect(numbers(.missing) == ["14", "146"] && numbers(.owned) == ["147"])
        // The printing that's owned stands for the card, so the other one isn't missing.
        sets.countsUniqueCards = true
        #expect(numbers(.all) == ["14", "147"] && numbers(.missing) == ["14"])
        #expect(sets.openCount == .init(owned: 1, total: 2))

        workspace.addCards.text = "m10 14"
        workspace.addCards.submit()
        await workspace.addCards.finishSubmitting()
        await sets.refresh()
        #expect(sets.openCount?.isComplete == true && sets.cards.isEmpty)
    }

    @Test func onlyACompleteSetIsAtFullPercentage() {
        #expect(SetsModel.Count(owned: 0, total: 587).percentage == "0%")
        #expect(SetsModel.Count(owned: 1, total: 587).percentage == "Under 1%")
        #expect(SetsModel.Count(owned: 586, total: 587).percentage == "99%")
        #expect(SetsModel.Count(owned: 587, total: 587).percentage == "100%")
    }

    @Test func menusFollowTheSetsLayout() async throws {
        let workspace = try await makeWorkspace(["m10 146"])
        workspace.screen = .collection
        await workspace.collection.refresh()
        workspace.collection.selectAll()
        workspace.collection.layout = .sets
        #expect(workspace.collection.selection.isEmpty)
        workspace.showSelectedDetails()
        #expect(workspace.detail == nil)
        workspace.undo()
        #expect(workspace.session.owned.count == 1)

        workspace.sets.open(CardSet(code: "m10", name: "", releasedAt: ""))
        await workspace.sets.refresh()
        workspace.sets.selection = "m10-14"
        workspace.showSelectedDetails()
        #expect(workspace.detail?.printing.id == "m10-14")
    }

    /// A workspace with these cards added. M10 has a second printing of the Bolt, number 147.
    private func makeWorkspace(_ cards: [String]) async throws -> Workspace {
        let download = folder.appending(path: "cards.gz")
        try SampleCards.write(
            SampleCards.cards + [SampleCards.cards[1].replacing("146", with: "147")], to: download)
        let catalogue = try await CatalogueStore(folder: folder).replace(with: download, sourceDate: .now)
        let workspace = try Workspace(
            catalogue: catalogue, store: try CollectionStore(folder: folder),
            sets: try await catalogue.sets(), settings: MemorySettings())
        for card in cards {
            workspace.addCards.text = card
            workspace.addCards.submit()
        }
        await workspace.addCards.finishSubmitting()
        await workspace.sets.refresh()
        return workspace
    }
}
