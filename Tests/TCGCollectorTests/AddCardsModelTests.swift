import Foundation
import Samples
import Testing
@testable import CatalogueKit
@testable import CollectionKit
@testable import TCGCollector

/// Keeps settings out of the Preferences folder, where even deleted test suites leave files.
final class MemorySettings: UserDefaults {
    private var values: [String: Any] = [:]
    override func set(_ value: Any?, forKey key: String) { values[key] = value }
    override func string(forKey key: String) -> String? { values[key] as? String }
    override func set(_ value: Bool, forKey key: String) { values[key] = value }
    override func bool(forKey key: String) -> Bool { values[key] as? Bool ?? false }
}

@MainActor @Suite final class AddCardsModelTests {
    nonisolated let folder = FileManager.default.temporaryDirectory.appending(path: "tcg-tests-\(UUID())")
    let settings = MemorySettings()

    deinit { try? FileManager.default.removeItem(at: folder) }

    @Test func returnAddsTheSelectedCard() async throws {
        let model = try await makeModel()
        try await type("lea 161", in: model)
        model.submit()
        #expect(model.text.isEmpty)
        #expect(try owned() == ["lea 161 nonfoil NM en x1"])
        #expect(model.recent.count == 1)
    }

    @Test func returnBeforeResultsAddsWhatWasTyped() async throws {
        let model = try await makeModel()
        try await type("helix", in: model)
        // Typed and submitted before the search could run, one straight after another.
        for text in ["lea 161", "m10 14", "atq 85"] {
            model.text = text
            model.submit()
        }
        await model.finishSubmitting()
        #expect(model.recent.map { model.label($0.printing) } == ["ATQ 85", "M10 14", "LEA 161"])
        #expect(try owned().count == 3)
    }

    @Test func numberThatDoesNotExistAddsNothing() async throws {
        let model = try await makeModel()
        model.lockedSet = model.sets.first { $0.code == "m10" }
        try await type("1", in: model)
        #expect(model.results.count == 2 && model.selection == nil)
        model.submit()
        #expect(try owned().isEmpty)
        #expect(model.message?.isProblem == true)
        // Picking one with the arrow keys is a clear choice.
        model.moveSelection(by: 1)
        model.submit()
        #expect(try owned() == ["m10 14 nonfoil NM en x1"])

        // The same when Return comes before the results. The text comes back to be fixed.
        model.text = "99"
        model.submit()
        await model.finishSubmitting()
        #expect(model.text == "99" && model.recent.count == 1)
    }

    @Test func setsThePricePaid() async throws {
        let model = try await makeModel()
        model.text = "lea 161"
        model.submit()
        await model.finishSubmitting()
        #expect(!model.setPaid("a lot", for: model.recent[0]))
        #expect(model.setPaid("12,50", for: model.recent[0]))
        #expect(model.recent[0].details.paid?.cents == 1250)
        #expect(model.message?.text.contains("paid") == true)

        // Another copy costs the same, but the next card typed starts without a price.
        model.repeatLast()
        #expect(try CollectionStore(folder: folder).entries().map(\.quantity) == [2])
        model.text = "lea 161"
        model.submit()
        await model.finishSubmitting()
        #expect(model.recent[0].details.paid == nil)
        #expect(try CollectionStore(folder: folder).entries().map(\.quantity) == [2, 1])
        // Correcting something else keeps the price.
        model.change(model.recent[1], to: { var new = model.recent[1].details; new.condition = "EX"; return new }())
        #expect(model.recent[1].details.paid?.cents == 1250)
        #expect(model.setPaid("", for: model.recent[1]) && model.recent[1].details.paid == nil)
    }

    @Test func locksSetsFromTextOrSelection() async throws {
        let model = try await makeModel()
        model.text = "M10"
        model.toggleSetLock()
        #expect(model.lockedSet?.code == "m10" && model.text.isEmpty)
        try await type("146", in: model)
        model.submit()
        #expect(try owned() == ["m10 146 nonfoil NM en x1"])
        model.toggleSetLock()
        #expect(model.lockedSet == nil)
        try await type("helix", in: model)
        model.toggleSetLock()
        #expect(model.lockedSet?.code == "tst")
    }

    @Test func usesAFinishThatExistsAndSaysSo() async throws {
        let model = try await makeModel()
        model.defaults.finish = "foil"
        try await type("lea 161", in: model)
        model.submit()
        #expect(try owned() == ["lea 161 nonfoil NM en x1"])
        #expect(model.message?.text.contains("no foil version") == true)
        #expect(model.defaults.finish == "foil") // the next card still gets it
        try await type("isd 51", in: model)
        model.submit()
        #expect(model.recent.first?.details.finish == "foil")
    }

    @Test func correctsRepeatsAndUndoes() async throws {
        let model = try await makeModel()
        try await type("isd 51", in: model)
        model.submit()
        model.repeatLast()
        #expect(try owned() == ["isd 51 nonfoil NM en x2"])
        model.changeLast { $0.finish = "foil"; $0.condition = "EX" }
        #expect(try owned() == ["isd 51 foil EX en x1", "isd 51 nonfoil NM en x1"])
        model.changeLast { $0.finish = "etched" } // doesn't exist, so nothing changes
        #expect(model.recent.first?.details.finish == "foil")
        model.undoLast()
        #expect(try owned() == ["isd 51 nonfoil NM en x1"])
        model.undoLast()
        model.undoLast()
        #expect(try owned().isEmpty && model.recent.isEmpty)
    }

    @Test func listsCardsBeforeTypingWithoutAddingThem() async throws {
        let model = try await makeModel()
        try await type("", in: model)
        #expect(model.results.count == 9 && model.selection == nil)
        model.submit()
        #expect(try owned().isEmpty)

        model.lockedSet = model.sets.first { $0.code == "m10" }
        try await type("", in: model)
        #expect(model.results.map(\.collectorNumber) == ["14", "146"])

        // Picking cards from the list keeps the place in it.
        model.moveSelection(by: 1)
        model.submit()
        model.moveSelection(by: 1)
        model.submit()
        #expect(try owned() == ["m10 14 nonfoil NM en x1", "m10 146 nonfoil NM en x1"])

        // Typing a card brings the list back with nothing picked.
        try await type("14", in: model)
        model.submit()
        #expect(model.showsCurrentResults && model.results.count == 2 && model.selection == nil)
        model.submit()
        #expect(model.recent.count == 3)
    }

    @Test func knowsWhatIsOwned() async throws {
        let model = try await makeModel()
        try await type("lea 161", in: model)
        #expect(model.owned.isEmpty)
        model.submit()
        model.repeatLast()
        #expect(model.owned == ["lea-161": 2])
        #expect(try await makeModel().owned == ["lea-161": 2])
        model.undoLast()
        model.undoLast()
        #expect(model.owned.isEmpty)
    }

    @Test func remembersDefaults() async throws {
        let model = try await makeModel()
        model.defaults = CopyDetails(finish: "foil", condition: "GD", language: "pt")
        model.lockedSet = model.sets.first { $0.code == "lea" }
        let next = try await makeModel()
        #expect(next.defaults == model.defaults && next.lockedSet?.code == "lea")
    }

    @Test func arrowsStayInsideTheResults() async throws {
        let model = try await makeModel()
        try await type("light", in: model)
        #expect(model.selection == 0)
        model.moveSelection(by: -1)
        #expect(model.selection == 0)
        model.moveSelection(by: 2)
        #expect(model.selection == 2)
        model.moveSelection(by: 2)
        #expect(model.selection == 2)
    }

    private func makeModel() async throws -> AddCardsModel {
        let store = CatalogueStore(folder: folder)
        let download = folder.appending(path: "cards.gz")
        try SampleCards.write(to: download)
        let catalogue = try await store.replace(with: download, sourceDate: .now)
        return AddCardsModel(
            catalogue: catalogue, session: try CollectionSession(store: CollectionStore(folder: folder)),
            sets: try await catalogue.sets(), settings: settings)
    }

    /// Types and waits for the results to show.
    private func type(_ text: String, in model: AddCardsModel) async throws {
        model.text = text
        for _ in 0..<500 where model.results.isEmpty || !model.showsCurrentResults {
            try await Task.sleep(for: .milliseconds(2))
        }
        #expect(model.showsCurrentResults)
    }

    private func owned() throws -> [String] {
        try CollectionStore(folder: folder).entries().map {
            "\($0.card.setCode) \($0.card.collectorNumber) \($0.details.finish) \($0.details.condition) \($0.details.language) x\($0.quantity)"
        }.sorted()
    }
}
