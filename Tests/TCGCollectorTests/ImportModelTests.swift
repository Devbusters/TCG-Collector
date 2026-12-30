import Foundation
import Samples
import Testing
@testable import CatalogueKit
@testable import CollectionKit
@testable import TCGCollector

@MainActor @Suite final class ImportModelTests {
    nonisolated let folder = FileManager.default.temporaryDirectory.appending(path: "tcg-tests-\(UUID())")

    deinit { try? FileManager.default.removeItem(at: folder) }

    @Test func matchesByIDThenNumberThenName() async throws {
        let plan = try await plan("""
            Name,Set,Collector Number,Foil,Quantity,Scryfall ID
            Whatever it says,,,,1,LEA-161
            lightning bolt,LEA,0161,,1,
            Seance,Set dka,,,1,
            Delver of Secrets,isd,51,foil,2,
            Delver of Secrets,isd,,,1,not-an-id
            Lightning Bolt,m10,999,,1,
            """)
        #expect(plan.cards.map(\.printing.id) == ["lea-161", "lea-161", "dka-20", "isd-51", "isd-51", "m10-146"])
        #expect(plan.cards.map(\.finish) == ["nonfoil", "nonfoil", "nonfoil", "foil", "nonfoil", "nonfoil"])
        #expect(plan.copies == 7 && plan.problems.isEmpty)
        #expect(plan.notes == [.init(text: "No condition is given, so Near Mint is used", lines: 6)])
    }

    @Test func explainsWhatItCannotFind() async throws {
        let plan = try await plan("""
            Name,Set,Collector Number,Foil,Condition
            Lightning Bolt,lea,162,foil,NM
            Lightning Helix,lea,161,,NM
            Lightning Bolt,zzz,161,,NM
            Lightning Bolt,,,,NM
            Lightning Helix,lea,,,NM
            Delver of Secrets,isd,51,etched,NM
            """)
        // The Bolt only comes in nonfoil, so there is no doubt which one it is.
        #expect(plan.cards.map(\.finish) == ["nonfoil"] && plan.notes.count == 1)
        #expect(plan.problems.map(\.reason) == [
            "lea 161 is Lightning Bolt.", "The catalogue has no set called “zzz”.",
            "The file doesn't say which set it's from.", "It isn't in lea.",
            "This printing has no etched version.",
        ])
        #expect(plan.problems.map(\.line) == [3, 4, 5, 6, 7])
    }

    @Test func neverGuessesBetweenVersions() async throws {
        var cards = SampleCards.cards
        cards.append(cards[0].replacing("lea-161", with: "lea-162").replacing("\"161\"", with: "\"162\""))
        let plan = try await plan("Name,Set\nLightning Bolt,lea", cards: cards)
        #expect(plan.problems.map(\.reason) == ["lea has 2 versions of it, and the file doesn't say which."])
    }

    @Test func addsAndUndoes() async throws {
        let workspace = try await makeWorkspace()
        let before = try workspace.session.entries()
        workspace.collection.layout = .sets
        let model = try importModel(workspace)
        await model.read()
        #expect(model.ownedCopies == 1 && model.sharedCopies == 1)
        #expect(!model.canImport) // until it's said what happens to the card already there
        await model.save()
        #expect(try workspace.session.entries() == before)

        model.existing = .keep
        model.currency = .dollar
        await model.save()
        #expect(model.stage == .done)
        let entries = try workspace.session.entries()
        // The Bolt without a price joins the one already there. The one with a price doesn't.
        #expect(entries.map(\.quantity) == [3, 1, 4])
        #expect(entries[0].id == before[0].id && entries[0].notes == "Signed")
        #expect(entries[0].addedAt < before[0].addedAt)
        #expect(entries[1].details.paid == Paid(cents: 500, currency: "USD"))
        #expect(workspace.collection.totals.cards == 8 && workspace.session.owned["lea-161"] == 4)
        #expect(workspace.screen == .collection && workspace.collection.layout == .images)

        workspace.undo()
        #expect(try workspace.session.entries() == before)
        #expect(workspace.collection.totals.cards == 1)
    }

    @Test func replacesAndUndoes() async throws {
        let workspace = try await makeWorkspace()
        let before = try workspace.session.entries()
        let model = try importModel(workspace)
        await model.read()
        model.existing = .replace
        await model.save()
        #expect(try workspace.session.entries().map(\.quantity) == [2, 1, 4])

        // The cards taken out are also in a backup of their own.
        let backups = try FileManager.default.contentsOfDirectory(atPath: folder.appending(path: "Backups").path)
        let name = try #require(backups.first { $0.hasPrefix("before-import-") })
        try FileManager.default.createDirectory(at: folder.appending(path: "old"), withIntermediateDirectories: true)
        try FileManager.default.copyItem(
            at: folder.appending(path: "Backups/\(name)"), to: folder.appending(path: "old/collection.sqlite"))
        #expect(try CollectionStore(folder: folder.appending(path: "old")).entries() == before)

        workspace.undo()
        #expect(try workspace.session.entries() == before)
    }

    @Test func undoingLeavesLaterChangesAlone() async throws {
        let workspace = try await makeWorkspace()
        let model = try importModel(workspace)
        await model.read()
        model.existing = .keep
        await model.save()
        let id = try #require(try workspace.session.entries().first).id
        try workspace.session.save { try $0.remove(from: id) }
        let changed = try workspace.session.entries()
        workspace.undo()
        #expect(try workspace.session.entries() == changed)
        #expect(workspace.collection.message?.isProblem == true)
    }

    @Test func importsItsOwnExportUnchanged() async throws {
        let workspace = try await makeWorkspace()
        let first = try importModel(workspace)
        await first.read()
        first.existing = .keep
        await first.save()
        let before = try workspace.session.entries()
        let file = folder.appending(path: "own.csv")
        try Data(workspace.session.csv().utf8).write(to: file)

        workspace.startImport(of: file)
        let model = try #require(workspace.importing)
        await model.read()
        model.existing = .replace
        await model.save()
        let after = try workspace.session.entries()
        #expect(after.map(\.card) == before.map(\.card) && after.map(\.details) == before.map(\.details))
        #expect(after.map(\.quantity) == before.map(\.quantity) && after.map(\.notes) == before.map(\.notes))
    }

    @Test func reportsAFileItCannotRead() async throws {
        let workspace = try await makeWorkspace()
        let file = folder.appending(path: "other.csv")
        try Data("Date,Amount\n1,2".utf8).write(to: file)
        workspace.startImport(of: file)
        let model = try #require(workspace.importing)
        await model.read()
        #expect(model.stage == .failed(ImportError.notACardList.localizedDescription) && !model.canImport)
    }

    private func importModel(_ workspace: Workspace) throws -> ImportModel {
        let file = folder.appending(path: "list.csv")
        try Data("""
            Quantity,Name,Set,Collector Number,Foil,Condition,Purchase Price,Signed,Added
            2,Lightning Bolt,lea,161,,NM,,true,2020-01-01T00:00:00Z
            1,Lightning Bolt,lea,161,,NM,5,,
            4,Delver of Secrets,isd,51,foil,EX,,,
            """.utf8).write(to: file)
        workspace.startImport(of: file)
        return try #require(workspace.importing)
    }

    private func plan(_ text: String, cards: [String] = SampleCards.cards) async throws -> ImportPlan {
        try await ImportPlan(Data(text.utf8), catalogue: makeCatalogue(cards), game: .magic)
    }

    private func makeCatalogue(_ cards: [String] = SampleCards.cards) async throws -> Catalogue {
        let download = folder.appending(path: "cards.gz")
        try SampleCards.write(cards, to: download)
        return try await CatalogueStore(folder: folder).replace(with: download, sourceDate: .now)
    }

    /// A workspace with one Lightning Bolt in it.
    private func makeWorkspace() async throws -> Workspace {
        let catalogue = try await makeCatalogue()
        let workspace = try Workspace(
            catalogue: catalogue, store: try CollectionStore(folder: folder),
            sets: try await catalogue.sets(), settings: MemorySettings())
        workspace.addCards.text = "lea 161"
        workspace.addCards.submit()
        await workspace.addCards.finishSubmitting()
        return workspace
    }
}
