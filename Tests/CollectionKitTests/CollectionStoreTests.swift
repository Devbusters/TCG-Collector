import Foundation
import GRDB
import Testing
@testable import CollectionKit

@Suite final class CollectionStoreTests {
    let folder = FileManager.default.temporaryDirectory.appending(path: "tcg-tests-\(UUID())")
    let nearMint = CopyDetails(finish: "nonfoil", condition: "NM", language: "en")
    let foil = CopyDetails(finish: "foil", condition: "NM", language: "en")
    let bolt = CardReference(
        game: "magic", source: "scryfall", sourceID: "bolt", name: "Lightning Bolt",
        setCode: "lea", setName: "Alpha", collectorNumber: "161")
    let helix = CardReference(
        game: "magic", source: "scryfall", sourceID: "helix", name: "Lightning Helix",
        setCode: "rav", setName: "Ravnica", collectorNumber: "213")

    deinit { try? FileManager.default.removeItem(at: folder) }

    @Test func joinsIdenticalCopies() throws {
        let store = try CollectionStore(folder: folder)
        let first = try store.add(bolt, nearMint)
        let second = try store.add(bolt, nearMint)
        let other = try store.add(bolt, foil)
        #expect(second.id == first.id && second.quantity == 2)
        #expect(other.id != first.id && other.quantity == 1)
    }

    @Test func survivesReopening() throws {
        let saved = try CollectionStore(folder: folder).add(bolt, foil)
        let reopened = try #require(try CollectionStore(folder: folder).entries().first)
        #expect(reopened.card == bolt && reopened.details == foil)
        #expect(abs(reopened.addedAt.timeIntervalSince(saved.addedAt)) < 0.01)
    }

    @Test func removesCopies() throws {
        let store = try CollectionStore(folder: folder)
        let entry = try store.add(bolt, nearMint, count: 2)
        try store.remove(from: entry.id)
        #expect(try store.entries().map(\.quantity) == [1])
        try store.remove(from: entry.id)
        #expect(try store.entries().isEmpty)
        #expect(throws: CollectionError.notEnoughCopies) { try store.remove(from: entry.id) }
    }

    @Test func correctsOneCopyOfSeveral() throws {
        let store = try CollectionStore(folder: folder)
        let entry = try store.add(bolt, nearMint, count: 3)
        let changed = try store.change(of: entry.id, to: foil)
        #expect(changed.details == foil && changed.quantity == 1)
        #expect(try store.entries().map(\.quantity).sorted() == [1, 2])
        // Changing it back joins the others again.
        try store.change(of: changed.id, to: nearMint)
        #expect(try store.entries().map(\.quantity) == [3])
    }

    @Test func editsSeveralEntriesAndUndoes() throws {
        let store = try CollectionStore(folder: folder)
        let first = try store.add(bolt, nearMint, count: 2)
        let second = try store.add(helix, foil)
        let before = try store.entries()

        let edit = try store.edit([first.id, second.id]) { $0.details.condition = "EX" }
        #expect(try store.entries().map(\.id) == [first.id, second.id])
        #expect(try store.entries().map(\.details.condition) == ["EX", "EX"])
        try store.undo(edit)
        #expect(try store.entries() == before)
    }

    @Test func joinsEntriesThatBecomeIdentical() throws {
        let store = try CollectionStore(folder: folder)
        let plain = try store.add(bolt, nearMint, count: 2)
        let shiny = try store.add(bolt, foil)
        _ = try store.edit([plain.id]) { $0.notes = "from Ana" }
        _ = try store.edit([shiny.id]) { $0.notes = "signed" }
        let before = try store.entries()

        // Both are in the list, and the first joins the second.
        let edit = try store.edit([plain.id, shiny.id]) { $0.details.finish = "foil" }
        let joined = try #require(try store.entries().first)
        #expect(try store.entries().count == 1)
        #expect(joined.quantity == 3 && joined.notes == "signed\nfrom Ana")
        try store.undo(edit)
        #expect(try store.entries() == before)
    }

    @Test func editsOneCopyOfSeveral() throws {
        let store = try CollectionStore(folder: folder)
        let entry = try store.add(bolt, nearMint, count: 3)
        let before = try store.entries()
        let edit = try store.edit([entry.id], copies: 1) { $0.details.finish = "foil" }
        #expect(try store.entries().map(\.quantity) == [2, 1])
        try store.undo(edit)
        #expect(try store.entries() == before)
    }

    @Test func deletesEntriesWithNoCopiesLeft() throws {
        let store = try CollectionStore(folder: folder)
        let ids = [try store.add(bolt, nearMint).id, try store.add(helix, foil, count: 4).id]
        let before = try store.entries()
        let edit = try store.edit(ids) { $0.quantity = 0 }
        #expect(try store.entries().isEmpty)
        try store.undo(edit)
        #expect(try store.entries() == before)
        #expect(try store.edit(ids) { $0.details.language = "en" }.isEmpty)
    }

    @Test func undoNeverLosesLaterChanges() throws {
        let store = try CollectionStore(folder: folder)
        let entry = try store.add(bolt, nearMint)
        let edit = try store.edit([entry.id]) { $0.details.condition = "EX" }
        // Another near mint copy arrives, so the old entry can't simply come back.
        try store.add(bolt, nearMint)
        let later = try store.entries()
        #expect(throws: CollectionError.changedSince) { try store.undo(edit) }
        #expect(try store.entries() == later)
        // Nor if the edited entry itself has changed.
        try store.add(bolt, CopyDetails(finish: "nonfoil", condition: "EX", language: "en"))
        #expect(throws: CollectionError.changedSince) { try store.undo(edit) }
        #expect(try store.entries().map(\.quantity) == [2, 1])
    }

    @Test func savesAllOfAnEditOrNone() throws {
        let store = try CollectionStore(folder: folder)
        let entry = try store.add(bolt, nearMint)
        let before = try store.entries()
        #expect(throws: CollectionError.notEnoughCopies) {
            try store.edit([entry.id, 999]) { $0.quantity = 0 }
        }
        #expect(try store.entries() == before)
    }

    @Test func countsCopiesOfEachPrinting() throws {
        let store = try CollectionStore(folder: folder)
        try store.add(bolt, nearMint, count: 2)
        try store.add(bolt, foil)
        #expect(try store.quantities(game: "magic", source: "scryfall") == ["bolt": 3])
        #expect(try store.quantities(game: "pokemon", source: "scryfall").isEmpty)
    }

    @Test func leavesUnreadableFileAlone() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "collection.sqlite")
        let damaged = Data("not a database, but maybe someone's cards".utf8)
        try damaged.write(to: file)
        #expect(throws: (any Error).self) { try CollectionStore(folder: folder) }
        #expect(try Data(contentsOf: file) == damaged)
    }

    @Test func refusesNewerCollection() throws {
        let store = try CollectionStore(folder: folder)
        try store.add(bolt, nearMint)
        try DatabaseQueue(path: store.file.path).write {
            try $0.execute(sql: "INSERT INTO grdb_migrations VALUES ('99 future')")
        }
        #expect(throws: CollectionError.newerVersion) { try CollectionStore(folder: folder) }
    }

    @Test func backsUpOnlyChanges() throws {
        let store = try CollectionStore(folder: folder)
        let day1 = Date(timeIntervalSince1970: 1_798_000_000)
        let day2 = day1.addingTimeInterval(86_400)

        try store.backUpIfNeeded(now: day1)
        #expect(try store.backups().isEmpty) // nothing to protect yet

        let entry = try store.add(bolt, nearMint)
        try store.backUpIfNeeded(now: day1)
        try store.backUpIfNeeded(now: day2)
        #expect(try store.backups().count == 1) // unchanged on day 2

        try store.add(bolt, foil)
        try store.backUpIfNeeded(now: day2)
        #expect(try store.backups().count == 2)
        #expect(try count(in: store.backups()[0]) == 1)
        #expect(try count(in: store.backups()[1]) == 2)

        // Losing every card keeps the good backup.
        try store.remove(from: entry.id)
        try store.remove(from: try #require(try store.entries().first).id)
        try store.backUpIfNeeded(now: day2)
        #expect(try count(in: store.backups()[1]) == 2)
    }

    @Test func keepsThirtyBackups() throws {
        let store = try CollectionStore(folder: folder)
        for day in 0..<32 {
            try store.add(bolt, nearMint)
            try store.backUpIfNeeded(now: Date(timeIntervalSince1970: 1_798_000_000 + Double(day) * 86_400))
        }
        #expect(try store.backups().count == 30)
        #expect(try count(in: store.backups()[29]) == 1)
    }

    private func count(in backup: URL) throws -> Int {
        try DatabaseQueue(path: backup.path).read {
            try Int.fetchOne($0, sql: "SELECT count(*) FROM entry") ?? 0
        }
    }
}
