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

    @Test func comparesPricesWithWhatWasPaid() async throws {
        let workspace = try await makeWorkspace(["lea 161", "lea 161", "isd 51"])
        let model = workspace.collection
        workspace.screen = .collection
        let bolt = try #require(model.items.first { $0.name == "Lightning Bolt" })
        #expect(model.totals.change == nil && model.paidText.isEmpty)

        // One copy cost 300, which parts it from the other.
        model.select(bolt, .only)
        model.draftPaid("300", copies: 1)
        #expect(model.paidText == "300" && model.items.count == 2)
        model.commitDrafts()
        let paid = try #require(model.items.first { $0.entry.details.paid != nil })
        #expect(paid.change == PriceChange(paid: 30000, now: 37546, currency: .euro))
        #expect(paid.change?.cents == 7546 && paid.change?.text.hasPrefix("Up") == true)
        #expect(paid.change?.text.contains("25") == true)

        // A card without a price today has nothing to compare.
        let delver = try #require(model.items.first { $0.name != "Lightning Bolt" })
        model.select(delver, .only)
        model.draftPaid("2,5")
        model.select(paid, .only) // moving on saves it
        #expect(model.items.first { $0.id == delver.id }?.entry.details.paid == Paid(cents: 250, currency: "EUR"))
        #expect(model.items.first { $0.id == delver.id }?.change == nil)
        #expect(model.totals.change?.cents == 7546 && model.totals.compared == 1)

        // Euros paid are still compared with euros when dollars are shown.
        workspace.session.currency = .dollar
        await model.refresh()
        #expect(model.items.first { $0.id == paid.id }?.change?.cents == 7546)
        #expect(model.totals.change == nil && model.paidCurrency == .euro)

        model.draftPaid("lots")
        model.commitDrafts()
        #expect(model.message?.isProblem == true)
        #expect(model.items.first { $0.id == paid.id }?.entry.details.paid?.cents == 30000)

        model.draftPaid("")
        workspace.undo() // saves what's being typed, then undoes that
        #expect(model.items.first { $0.id == paid.id }?.entry.details.paid?.cents == 30000)
        model.selectAll()
        #expect(model.paidIsMixed && model.paidText.isEmpty)
        model.commitDrafts() // nothing typed, so nothing changes
        #expect(model.items.compactMap(\.entry.details.paid).count == 2)
    }

    @Test func readsTypedAmounts() {
        for (text, cents) in [("2.50", 250), ("2,5", 250), (" 3 ", 300), ("0", 0), ("4.", 400)] {
            #expect(Currency.cents(from: text) == cents, "\(text)")
        }
        for text in ["", "abc", "-1", "1.234,50", "2.505", "€2"] {
            #expect(Currency.cents(from: text) == nil, "\(text)")
        }
        #expect(Currency.cents(from: Currency.typed(123_456)) == 123_456)
        #expect(!PriceChange(paid: 0, now: 100, currency: .euro).amount.contains("%"))
        #expect(PriceChange(paid: 200, now: 100, currency: .euro).text.hasPrefix("Down"))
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

    @Test func updatingTheCatalogueLeavesTheCollectionAlone() async throws {
        let workspace = try await makeWorkspace(["lea 161", "isd 51"])
        let (model, adding) = (workspace.collection, workspace.addCards)
        let bolt = try #require(model.items.first { $0.name == "Lightning Bolt" })
        model.select(bolt, .only)
        model.draftNotes("half typed", for: bolt)
        adding.text = "lightning"
        while !adding.showsCurrentResults { try await Task.sleep(for: .milliseconds(5)) }
        adding.moveSelection(by: 1)
        let picked = adding.selectedPrinting
        let before = try workspace.session.entries()

        // The new file has another price for the Bolt, one more card and no Delver.
        var cards = SampleCards.cards.filter { !$0.contains("Delver") }
            .map { $0.replacing("375.46", with: "400.00") }
        cards.append(SampleCards.cards[2].replacing("rav", with: "new"))
        let download = folder.appending(path: "newer.gz")
        try SampleCards.write(cards, to: download)
        let newer = try await CatalogueStore(folder: folder).replace(with: download, sourceDate: .now)
        try await workspace.use(newer)

        #expect(try workspace.session.entries() == before)
        #expect(model.items.map(\.name).sorted() == before.map(\.card.name).sorted())
        #expect(model.items.first { $0.name == "Lightning Bolt" }?.price == 40000)
        #expect(model.items.first { $0.name != "Lightning Bolt" }?.card == nil)
        #expect(model.selection == [bolt.id] && model.notes(for: bolt) == "half typed")
        #expect(adding.text == "lightning" && adding.selectedPrinting == picked)
        #expect(adding.sets.contains { $0.code == "new" })
        #expect(try await adding.catalogue.search("new 213").firstIsMatch)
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
