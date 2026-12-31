import Foundation
import Samples
import Testing
@testable import CatalogueKit
@testable import CollectionKit
@testable import TCGCollector

@MainActor @Suite final class ShoppingListTests {
    nonisolated let folder = FileManager.default.temporaryDirectory.appending(path: "tcg-tests-\(UUID())")

    deinit { try? FileManager.default.removeItem(at: folder) }

    @Test func writesEachShopsFormat() {
        let cards = [
            card("Lightning Bolt", "1"), card("Lightning Bolt", "300"),
            card("Fire // Ice", "2", type: "Instant // Instant"),
            card("Walk-In Closet // Forgotten Cellar", "3",
                 type: "Enchantment — Room // Enchantment — Room"),
            card("Bonecrusher Giant // Stomp", "4", type: "Creature — Giant // Instant — Adventure"),
            card("Delver of Secrets // Insectile Aberration", "5",
                 type: "Creature — Human // Creature — Insect", faces: 2),
            card("Sol Ring // Sol Ring", "6", type: "Artifact // Artifact", faces: 2),
        ]
        #expect(ShoppingFormat.cardmarket.lines(cards, includesSet: true) == [
            "2 Lightning Bolt (Test Set)", "1 Fire // Ice (Test Set)",
            "1 Walk-In Closet // Forgotten Cellar (Test Set)", "1 Bonecrusher Giant // Stomp (Test Set)",
            "1 Delver of Secrets // Insectile Aberration (Test Set)", "1 Sol Ring (Test Set)",
        ])
        #expect(ShoppingFormat.cardTrader.lines(cards, includesSet: true) == [
            "1 Lightning Bolt (TST) 1", "1 Lightning Bolt (TST) 300", "1 Fire // Ice (TST) 2",
            "1 Walk-In Closet // Forgotten Cellar (TST) 3", "1 Bonecrusher Giant (TST) 4",
            "1 Delver of Secrets (TST) 5", "1 Sol Ring (TST) 6",
        ])
        #expect(ShoppingFormat.cardTrader.lines(cards, includesSet: false).first == "2 Lightning Bolt")
    }

    @Test func choosesByPriceAndByHand() async throws {
        // M10 has numbers 14 (no price) and 146, and 147 and 148 with prices.
        let list = try await makeList(owning: "m10 146")
        #expect(list.items.map(\.id) == ["m10-14", "m10-147", "m10-148"])
        #expect(list.summary == "3 cards, about \(Currency.euro.format(1750) as String) plus 1 without a price")
        list.sort = .dearest
        #expect(list.items.map(\.id) == ["m10-148", "m10-147", "m10-14"])

        list.limitText = "2,50"
        #expect(list.limit == 250 && list.items.map(\.id) == ["m10-147"])
        list.limitText = "cheap"
        #expect(list.limitIsUnclear && list.items.count == 3)
        list.limitText = ""

        list.setIncluded(false, list.items[0])
        #expect(list.chosen.map(\.id) == ["m10-147", "m10-14"])
        list.format = .cardTrader
        #expect(list.text() == "1 Lightning Bolt (M10) 147\n1 Card Fourteen (M10) 14")
        list.includeAll(false)
        #expect(list.text().isEmpty && list.summary == "No cards chosen" && list.parts.isEmpty)
        list.includeAll(true)
        #expect(list.chosen.count == 3)
    }

    @Test func splitsLongListsForCardmarket() async throws {
        let extra = (200..<540).map {
            SampleCards.cards[4].replacing("\"14\"", with: "\"\($0)\"").replacing("m10-14", with: "m10-\($0)")
                .replacing("Card Fourteen", with: "Card \($0)")
        }
        let list = try await makeList(owning: "m10 14", extra: extra)
        list.format = .cardmarket
        #expect(list.parts.map(\.count).reduce(0, +) == list.lines.count)
        #expect(list.parts.first == 0..<150 && list.parts.count == 3)
        #expect(list.parts.map { list.text($0) }.joined(separator: "\n") == list.text())
        list.format = .cardTrader
        #expect(list.parts.count == 1)
    }

    private func card(_ name: String, _ number: String, type: String = "Instant", faces: Int = 1) -> CataloguedCard {
        CataloguedCard(
            printing: Printing(
                id: number, cardID: name, name: name, setCode: "tst", setName: "Test Set",
                collectorNumber: number, releasedAt: "2020-01-01", language: "en", rarity: "common",
                artist: nil, finishes: ["nonfoil"],
                images: Array(repeating: PrintingImage(grid: "", display: ""), count: faces)),
            facts: MagicFacts(colors: [], manaCost: nil, type: type), setReleasedAt: "2020-01-01", prices: [])
    }

    /// The list of what's missing from M10 after adding one card.
    private func makeList(owning card: String, extra: [String] = []) async throws -> ShoppingListModel {
        let priced = [("147", "2.50"), ("148", "15.00")].map { number, euros in
            SampleCards.cards[1].replacing("146", with: number)
                .replacing(#""prices": {}"#, with: #""prices": {"eur": "\#(euros)"}"#)
        }
        let download = folder.appending(path: "cards.gz")
        try SampleCards.write(SampleCards.cards + priced + extra, to: download)
        let catalogue = try await CatalogueStore(folder: folder).replace(with: download, sourceDate: .now)
        let workspace = try Workspace(
            catalogue: catalogue, store: try CollectionStore(folder: folder),
            sets: try await catalogue.sets(), settings: MemorySettings())
        workspace.addCards.text = card
        workspace.addCards.submit()
        await workspace.addCards.finishSubmitting()
        workspace.sets.open(CardSet(code: "m10", name: "Set m10", releasedAt: ""))
        await workspace.sets.refresh()
        workspace.sets.openShoppingList()
        let list = try #require(workspace.sets.shoppingList)
        await list.load()
        return list
    }
}
