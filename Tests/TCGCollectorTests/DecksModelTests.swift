import Foundation
import Samples
import Testing
@testable import CatalogueKit
@testable import CollectionKit
@testable import TCGCollector

@MainActor @Suite final class DecksModelTests {
    nonisolated let folder = FileManager.default.temporaryDirectory.appending(path: "tcg-tests-\(UUID())")

    deinit { try? FileManager.default.removeItem(at: folder) }

    @Test func saysWhatIsMissing() async throws {
        let workspace = try await makeWorkspace(["m10 146", "lea 161", "isd 51"])
        let model = workspace.decks
        try await create("4 Lightning Bolt\n1 Delver of Secrets\n2 Urza's Tower\n\n1 Lightning Bolt\nNo Such Card", in: model)
        #expect(model.open?.name == "Test" && model.open?.count(.main) == 7 && model.open?.count(.side) == 1)
        // Any printing counts, and the main deck comes before the sideboard.
        #expect(row("Lightning Bolt", model)?.have == 2)
        #expect(model.sections.last?.rows.first?.have == 0)
        #expect(model.needed == 8 && model.missing == 5)

        model.openShoppingList()
        let list = try #require(model.shoppingList)
        await list.load()
        list.format = .cardTrader
        #expect(list.text().split(separator: "\n").sorted() == ["2 Urza's Tower", "3 Lightning Bolt"])
        #expect(list.summary == "5 cards, about \(Currency.euro.format(3 * 37546) as String) plus 2 without a price")

        // Another deck uses the same copies.
        try await create("2 Lightning Bolt", in: model)
        #expect(model.missing == 0)
        model.leavesOutUsed = true
        #expect(model.missing == 2)
    }

    @Test func choosesAPicture() async throws {
        let model = try await makeWorkspace([]).decks
        func picture() async -> String? {
            await model.refreshPictures()
            return model.pictures[model.openID ?? 0]?.name
        }
        try await create("1 Urza's Tower\n4 Lightning Bolt (LEA) 161\n1 Helix", in: model)
        #expect(await picture() != nil)
        let bolt = try #require(row("Lightning Bolt", model))
        model.setPicture(bolt)
        #expect(await picture() == "Lightning Bolt")
        #expect(model.pictures[model.openID!]?.setCode == "lea") // the printing in the deck
        model.setQuantity(0, of: bolt)
        #expect(await picture() == "Helix")
        model.undo()
        #expect(await picture() == "Lightning Bolt")
        model.setPicture(nil)
        #expect(model.open?.pictureCardID == nil)
        model.move(try #require(row("Urza's Tower", model)), to: .commander)
        #expect(await picture() == "Urza's Tower")
    }

    @Test func editsAndUndoes() async throws {
        let model = try await makeWorkspace([]).decks
        try await create("1 Helix", in: model)
        model.addText = "lightning bolt"
        await model.addFirst()
        #expect(model.addText.isEmpty && model.open?.cards.map(\.name) == ["Helix", "Lightning Bolt"])
        await model.refresh()
        let bolt = try #require(row("Lightning Bolt", model))
        model.setQuantity(3, of: bolt)
        model.move(bolt, to: .side)
        #expect(model.open?.count(.side) == 3)
        model.setFormat("modern")
        #expect(model.problems == 2) // the samples aren't legal anywhere
        model.delete()
        #expect(model.decks.isEmpty && model.open == nil)
        for _ in 0..<4 { model.undo() }
        #expect(model.open?.cards.map(\.quantity) == [1, 1] && model.open?.format == "")
        model.undo()
        model.undo()
        model.undo()
        #expect(model.decks.isEmpty)
    }

    @Test func writesWhatItReads() async throws {
        let model = try await makeWorkspace([]).decks
        try await create("Commander\n1 Helix\n\nDeck\n2 Lightning Bolt (LEA) 161\n\nSideboard\n1 Card Fourteen\n\nMaybeboard\n1 Séance", in: model)
        #expect(model.open?.format == "commander")
        #expect(model.text == "Commander\n1 Helix\n\nDeck\n2 Lightning Bolt (LEA) 161\n\nSideboard\n1 Card Fourteen\n\nMaybeboard\n1 Séance")
        #expect(row("Séance", model)?.missing == 0)
    }

    @Test func searchesTheCollectionWithFilters() async throws {
        let workspace = try await makeWorkspace(["lea 161", "isd 51", "atq 85"])
        let model = workspace.collection
        func shown(_ text: String) async -> [String] {
            model.searchText = text
            await model.finishPreparing()
            return model.visible.map(\.entry.card.setCode).sorted()
        }
        #expect(await shown("c:u or eur>100") == ["isd", "lea"])
        #expect(await shown("bolt cond:nm") == ["lea"])
        #expect(await shown("-c:u lang:en") == ["atq", "lea"])
        #expect(await shown("place:none").count == 3)
        #expect(await shown("lea zz:1") == ["lea"] && model.searchProblems.count == 1)
        #expect(await shown("lea").count == 1 && model.searchProblems.isEmpty)

        model.showAll()
        model.selectAll()
        model.setPlace("Box 1")
        #expect(await shown("box:1 s:atq") == ["atq"])
        #expect(workspace.session.places == ["Box 1"])
        workspace.addCards.defaults.place = "Box 1"
        model.filters.place = "Box 1"
        model.renamePlace("Box 1", to: "Box 2")
        #expect(model.filters.place == "Box 2" && workspace.addCards.defaults.place == "Box 2")
        #expect(workspace.session.places == ["Box 2"])
        model.undo()
        model.undo()
        #expect(workspace.session.places.isEmpty && model.filters.place == nil)
    }

    private func row(_ name: String, _ model: DecksModel) -> DecksModel.Row? {
        model.sections.flatMap(\.rows).first { $0.card.name.hasPrefix(name) }
    }

    private func create(_ text: String, in model: DecksModel) async throws {
        model.startCreating()
        let new = try #require(model.creating)
        new.name = "Test"
        new.text = text
        await new.finishReading()
        #expect(new.unknown == (text.contains("No Such") ? ["1 No Such Card"] : []))
        model.create(new.deck)
        model.creating = nil
        await model.refresh()
        #expect(model.hasLoaded)
    }

    private func makeWorkspace(_ cards: [String]) async throws -> Workspace {
        let download = folder.appending(path: "cards.gz")
        try SampleCards.write(to: download)
        let catalogue = try await CatalogueStore(folder: folder).replace(with: download, sourceDate: .now)
        let workspace = try Workspace(
            catalogue: catalogue, store: try CollectionStore(folder: folder),
            sets: try await catalogue.sets(), settings: MemorySettings())
        for card in cards {
            workspace.addCards.text = card
            workspace.addCards.submit()
        }
        await workspace.addCards.finishSubmitting()
        await workspace.collection.refresh()
        return workspace
    }
}
