import Foundation
import GRDB

public enum CollectionError: LocalizedError, Equatable {
    case newerVersion
    case notEnoughCopies
    case changedSince

    public var errorDescription: String? {
        switch self {
        case .newerVersion:
            "This collection was saved by a newer version of the app. Install the latest version to open it."
        case .notEnoughCopies:
            "Those copies are no longer in the collection."
        case .changedSince:
            "Those cards have changed since, so this can't be undone."
        }
    }
}

/// The collection on disk. Every change is saved before its method returns.
public struct CollectionStore: Sendable {
    public let file: URL
    public let backupFolder: URL
    let database: DatabaseQueue

    /// Opens the collection, creating it if there is none. A file that can't be read is
    /// left alone and reported, never replaced.
    public init(folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        file = folder.appending(path: "collection.sqlite")
        backupFolder = folder.appending(path: "Backups")
        database = try DatabaseQueue(path: file.path)
        let migrator = Self.migrator
        guard try !database.read(migrator.hasBeenSuperseded) else {
            throw CollectionError.newerVersion
        }
        try backUpBeforeUpgrade(migrator)
        try migrator.migrate(database)
    }

    /// Keeps a copy of a collection from an earlier version, apart from the daily backups, which
    /// are replaced in time.
    private func backUpBeforeUpgrade(_ migrator: DatabaseMigrator) throws {
        let (done, isCurrent) = try database.read {
            (try migrator.appliedIdentifiers($0).count, try migrator.hasCompletedMigrations($0))
        }
        guard done > 0, !isCurrent else { return }
        try FileManager.default.createDirectory(at: backupFolder, withIntermediateDirectories: true)
        try copy(to: backupFolder.appending(path: "before-upgrade-from-\(done).sqlite"))
    }

    private static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        // Released migrations never change. Add a new one instead.
        migrator.registerMigration("1 entries") { db in
            try db.execute(sql: """
                CREATE TABLE entry (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    game TEXT NOT NULL,
                    source TEXT NOT NULL,
                    source_id TEXT NOT NULL,
                    card_name TEXT NOT NULL,
                    set_code TEXT NOT NULL,
                    set_name TEXT NOT NULL,
                    collector_number TEXT NOT NULL,
                    finish TEXT NOT NULL,
                    condition TEXT NOT NULL,
                    language TEXT NOT NULL,
                    quantity INTEGER NOT NULL CHECK (quantity > 0),
                    added_at DATETIME NOT NULL,
                    notes TEXT NOT NULL DEFAULT '',
                    UNIQUE (game, source, source_id, finish, condition, language)
                );
                """)
        }
        migrator.registerMigration("2 price paid") { db in
            // The rule for which copies are identical is part of the table, so it's made again.
            // It now includes the price. An unknown price counts as a price of its own.
            try db.execute(sql: """
                CREATE TABLE new_entry (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    game TEXT NOT NULL,
                    source TEXT NOT NULL,
                    source_id TEXT NOT NULL,
                    card_name TEXT NOT NULL,
                    set_code TEXT NOT NULL,
                    set_name TEXT NOT NULL,
                    collector_number TEXT NOT NULL,
                    finish TEXT NOT NULL,
                    condition TEXT NOT NULL,
                    language TEXT NOT NULL,
                    quantity INTEGER NOT NULL CHECK (quantity > 0),
                    added_at DATETIME NOT NULL,
                    notes TEXT NOT NULL DEFAULT '',
                    paid_cents INTEGER CHECK (paid_cents >= 0),
                    paid_currency TEXT,
                    CHECK ((paid_cents IS NULL) = (paid_currency IS NULL))
                );
                INSERT INTO new_entry (id, game, source, source_id, card_name, set_code, set_name,
                    collector_number, finish, condition, language, quantity, added_at, notes)
                SELECT id, game, source, source_id, card_name, set_code, set_name,
                    collector_number, finish, condition, language, quantity, added_at, notes
                FROM entry;
                DROP TABLE entry;
                ALTER TABLE new_entry RENAME TO entry;
                CREATE UNIQUE INDEX entry_identity ON entry (
                    game, source, source_id, finish, condition, language,
                    ifnull(paid_cents, -1), ifnull(paid_currency, ''));
                """)
        }
        migrator.registerMigration("3 places") { db in
            // Copies in different places are kept apart.
            try db.execute(sql: """
                ALTER TABLE entry ADD COLUMN place TEXT NOT NULL DEFAULT '';
                DROP INDEX entry_identity;
                CREATE UNIQUE INDEX entry_identity ON entry (
                    game, source, source_id, finish, condition, language,
                    ifnull(paid_cents, -1), ifnull(paid_currency, ''), place);
                """)
        }
        migrator.registerMigration("4 decks") { db in
            try db.execute(sql: """
                CREATE TABLE deck (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    game TEXT NOT NULL,
                    source TEXT NOT NULL,
                    name TEXT NOT NULL,
                    format TEXT NOT NULL,
                    created_at DATETIME NOT NULL
                );
                CREATE TABLE deck_card (
                    deck_id INTEGER NOT NULL REFERENCES deck (id) ON DELETE CASCADE,
                    position INTEGER NOT NULL,
                    card_id TEXT NOT NULL,
                    card_name TEXT NOT NULL,
                    printing_id TEXT,
                    board TEXT NOT NULL,
                    quantity INTEGER NOT NULL CHECK (quantity > 0),
                    PRIMARY KEY (deck_id, position)
                ) WITHOUT ROWID;
                """)
        }
        migrator.registerMigration("5 deck pictures") { db in
            try db.execute(sql: "ALTER TABLE deck ADD COLUMN picture_card_id TEXT")
        }
        return migrator
    }

    /// Adds copies, joining any identical ones already there. Returns the entry they are in.
    @discardableResult
    public func add(
        _ card: CardReference, _ details: CopyDetails, count: Int = 1, date: Date = .now
    ) throws -> CollectionEntry {
        try database.write { try Self.add(card, details, count: count, date: date, in: $0) }
    }

    /// Takes copies out of an entry, deleting it when none are left.
    public func remove(_ count: Int = 1, from entryID: Int64) throws {
        try database.write { _ = try Self.remove(count, from: entryID, in: $0) }
    }

    /// Corrects the details of some of an entry's copies. Returns the entry they end up in.
    @discardableResult
    public func change(
        _ count: Int = 1, of entryID: Int64, to details: CopyDetails
    ) throws -> CollectionEntry {
        try database.write { db in
            let old = try Self.remove(count, from: entryID, in: db)
            return try Self.add(old.card, details, count: count, date: old.addedAt, in: db)
        }
    }

    public func entries() throws -> [CollectionEntry] {
        try database.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM entry ORDER BY id").map(Self.entry)
        }
    }

    /// The entries for one printing.
    public func entries(game: String, source: String, sourceID: String) throws -> [CollectionEntry] {
        try database.read { db in
            try Row.fetchAll(db, sql: """
                SELECT * FROM entry WHERE game = ? AND source = ? AND source_id = ? ORDER BY id
                """, arguments: [game, source, sourceID]).map(Self.entry)
        }
    }

    /// Changes entries together: either all of them are saved or none.
    ///
    /// An entry that becomes identical to another joins it. One left without copies is deleted.
    /// - Parameters:
    ///   - copies: how many copies of each entry to change. The rest stay as they are.
    ///     Leave it out to change them all.
    public func edit(
        _ ids: [Int64], copies: Int? = nil, _ change: (inout CollectionEntry) -> Void
    ) throws -> CollectionEdit {
        try database.write { db in
            var edit = CollectionEdit()
            for id in ids {
                // An entry earlier in the list may already have joined this one.
                guard let old = try Self.fetch(id, in: db) else {
                    if edit.touched.contains(id) { continue }
                    throw CollectionError.notEnoughCopies
                }
                var new = old
                if let copies { new.quantity = min(copies, old.quantity) }
                let moving = new.quantity
                change(&new)
                if new.details == old.details, new.notes == old.notes, new.quantity == moving {
                    continue
                }
                edit.note(old)
                if moving < old.quantity {
                    try db.execute(
                        sql: "UPDATE entry SET quantity = quantity - ? WHERE id = ?",
                        arguments: [moving, id])
                } else {
                    try db.execute(sql: "DELETE FROM entry WHERE id = ?", arguments: [id])
                }
                guard new.quantity > 0 else { continue }

                if let twin = try Self.twin(of: new, in: db) {
                    edit.note(twin)
                    try Self.join(new, to: twin, in: db)
                } else {
                    let isWhole = moving == old.quantity
                    try Self.insert(new, id: isWhole ? id : nil, in: db)
                    edit.touched.insert(isWhole ? id : db.lastInsertedRowID)
                }
            }
            edit.after = try edit.touched.sorted().compactMap { try Self.fetch($0, in: db) }
            return edit
        }
    }

    /// Adds many cards together: either all of them are saved or none. Copies identical to some
    /// already there join them.
    /// - Parameter replacing: whether to take out everything already in the collection first.
    public func add(_ copies: [NewCopies], replacing: Bool) throws -> CollectionEdit {
        try database.write { db in
            var edit = CollectionEdit()
            if replacing {
                for old in try Row.fetchAll(db, sql: "SELECT * FROM entry ORDER BY id") {
                    edit.note(Self.entry(old))
                }
                try db.execute(sql: "DELETE FROM entry")
            }
            for copy in copies {
                let new = CollectionEntry(
                    id: 0, card: copy.card, details: copy.details, quantity: copy.quantity,
                    addedAt: copy.addedAt, notes: copy.notes)
                if let twin = try Self.twin(of: new, in: db) {
                    edit.note(twin)
                    try Self.join(new, to: twin, in: db)
                } else {
                    try Self.insert(new, id: nil, in: db)
                    edit.touched.insert(db.lastInsertedRowID)
                }
            }
            edit.after = try edit.touched.sorted().compactMap { try Self.fetch($0, in: db) }
            return edit
        }
    }

    /// Puts entries back as they were before an edit. Refuses if they have changed since,
    /// rather than losing the later change.
    public func undo(_ edit: CollectionEdit) throws {
        try database.write { db in
            let now = try edit.touched.sorted().compactMap { try Self.fetch($0, in: db) }
            guard now == edit.after else { throw CollectionError.changedSince }
            for id in edit.touched {
                try db.execute(sql: "DELETE FROM entry WHERE id = ?", arguments: [id])
            }
            for entry in edit.before {
                guard try Self.twin(of: entry, in: db) == nil else {
                    throw CollectionError.changedSince
                }
                try Self.insert(entry, id: entry.id, in: db)
            }
        }
    }

    /// Every place with cards in it, by name.
    public func places() throws -> [String] {
        try database.read { db in
            try String.fetchAll(db, sql: "SELECT DISTINCT place FROM entry WHERE place <> ''")
        }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// How many copies of each printing there are, by the source's ID, whatever their details.
    public func quantities(game: String, source: String) throws -> [String: Int] {
        try database.read { db in
            let rows = try Row.fetchAll(db, sql: """
                SELECT source_id, sum(quantity) AS total FROM entry
                WHERE game = ? AND source = ? GROUP BY source_id
                """, arguments: [game, source])
            return Dictionary(uniqueKeysWithValues: rows.map { ($0["source_id"], $0["total"]) })
        }
    }

    // MARK: - Steps shared by the changes above

    private static func fetch(_ id: Int64, in db: Database) throws -> CollectionEntry? {
        try Row.fetchOne(
            db.cachedStatement(sql: "SELECT * FROM entry WHERE id = ?"), arguments: [id]).map(entry)
    }

    /// Another entry for the same printing with the same details.
    private static func twin(
        of entry: CollectionEntry, in db: Database
    ) throws -> CollectionEntry? {
        try Row.fetchOne(db.cachedStatement(sql: """
            SELECT * FROM entry WHERE game = ? AND source = ? AND source_id = ?
                AND finish = ? AND condition = ? AND language = ?
                AND paid_cents IS ? AND paid_currency IS ? AND place = ?
            """), arguments: [
                entry.card.game, entry.card.source, entry.card.sourceID,
                entry.details.finish, entry.details.condition, entry.details.language,
                entry.details.paid?.cents, entry.details.paid?.currency, entry.details.place,
            ]).map(Self.entry)
    }

    /// Moves an entry's copies and notes into an identical one.
    private static func join(
        _ entry: CollectionEntry, to twin: CollectionEntry, in db: Database
    ) throws {
        var notes = twin.notes
        if !entry.notes.isEmpty, !notes.contains(entry.notes) {
            notes += (notes.isEmpty ? "" : "\n") + entry.notes
        }
        try db.cachedStatement(sql: """
            UPDATE entry SET quantity = quantity + ?, added_at = ?, notes = ? WHERE id = ?
            """).execute(arguments: [
                entry.quantity, min(twin.addedAt, entry.addedAt), notes, twin.id,
            ])
    }

    private static func insert(_ entry: CollectionEntry, id: Int64?, in db: Database) throws {
        try db.cachedStatement(sql: """
            INSERT INTO entry (id, game, source, source_id, card_name, set_code, set_name,
                collector_number, finish, condition, language, quantity, added_at, notes,
                paid_cents, paid_currency, place)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """).execute(arguments: [
                id, entry.card.game, entry.card.source, entry.card.sourceID, entry.card.name,
                entry.card.setCode, entry.card.setName, entry.card.collectorNumber,
                entry.details.finish, entry.details.condition, entry.details.language,
                entry.quantity, entry.addedAt, entry.notes,
                entry.details.paid?.cents, entry.details.paid?.currency, entry.details.place,
            ])
    }

    private static func add(
        _ card: CardReference, _ details: CopyDetails, count: Int, date: Date, in db: Database
    ) throws -> CollectionEntry {
        let row = try Row.fetchOne(db, sql: """
            INSERT INTO entry (game, source, source_id, card_name, set_code, set_name,
                collector_number, finish, condition, language, quantity, added_at,
                paid_cents, paid_currency, place)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT (game, source, source_id, finish, condition, language,
                    ifnull(paid_cents, -1), ifnull(paid_currency, ''), place)
                DO UPDATE SET quantity = quantity + excluded.quantity
            RETURNING *
            """, arguments: [
                card.game, card.source, card.sourceID, card.name, card.setCode, card.setName,
                card.collectorNumber, details.finish, details.condition, details.language,
                count, date, details.paid?.cents, details.paid?.currency, details.place,
            ])
        return entry(row!) // RETURNING always gives the row that was written
    }

    private static func remove(
        _ count: Int, from entryID: Int64, in db: Database
    ) throws -> CollectionEntry {
        guard let row = try Row.fetchOne(
            db, sql: "SELECT * FROM entry WHERE id = ? AND quantity >= ?",
            arguments: [entryID, count])
        else { throw CollectionError.notEnoughCopies }
        let old = entry(row)
        if old.quantity == count {
            try db.execute(sql: "DELETE FROM entry WHERE id = ?", arguments: [entryID])
        } else {
            try db.execute(
                sql: "UPDATE entry SET quantity = quantity - ? WHERE id = ?",
                arguments: [count, entryID])
        }
        return old
    }

    private static func entry(_ row: Row) -> CollectionEntry {
        CollectionEntry(
            id: row["id"],
            card: CardReference(
                game: row["game"], source: row["source"], sourceID: row["source_id"],
                name: row["card_name"], setCode: row["set_code"], setName: row["set_name"],
                collectorNumber: row["collector_number"]),
            details: CopyDetails(
                finish: row["finish"], condition: row["condition"], language: row["language"],
                paid: (row["paid_cents"] as Int?).map { Paid(cents: $0, currency: row["paid_currency"]) },
                place: row["place"]),
            quantity: row["quantity"],
            addedAt: row["added_at"],
            notes: row["notes"])
    }

    // MARK: - Backups

    static let backupsKept = 30

    /// Saves a copy of the collection as today's backup, if it changed since the last one.
    /// An empty one isn't copied, so losing everything can't overwrite a good backup.
    public func backUpIfNeeded(now: Date = .now) throws {
        let files = FileManager.default
        try files.createDirectory(at: backupFolder, withIntermediateDirectories: true)
        let existing = try backups()
        if let latest = existing.last,
           try modificationDate(latest) >= modificationDate(file) { return }
        let isEmpty = try database.read { db in
            try !Bool.fetchOne(db, sql: "SELECT EXISTS (SELECT 1 FROM entry) OR EXISTS (SELECT 1 FROM deck)")!
        }
        if isEmpty { return }

        let day = now.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())
        let backup = backupFolder.appending(path: "collection-\(day).sqlite")
        try copy(to: backup)
        for old in try backups().dropLast(Self.backupsKept) { try files.removeItem(at: old) }
    }

    /// Keeps a copy from just before an import, apart from the daily backups.
    public func backUpBeforeImport(now: Date = .now) throws {
        guard try !entries().isEmpty else { return }
        try FileManager.default.createDirectory(at: backupFolder, withIntermediateDirectories: true)
        let time = now.formatted(Date.ISO8601FormatStyle(timeZone: .current)
            .year().month().day().dateTimeSeparator(.space).time(includingFractionalSeconds: false))
            .replacing(":", with: "")
        try copy(to: backupFolder.appending(path: "before-import-\(time).sqlite"))
    }

    private func copy(to backup: URL) throws {
        let unfinished = backupFolder.appending(path: "unfinished.sqlite")
        try? FileManager.default.removeItem(at: unfinished)
        try database.writeWithoutTransaction { db in
            try db.execute(sql: "VACUUM INTO ?", arguments: [unfinished.path])
        }
        // Renaming replaces an earlier copy with this name in one step.
        guard rename(unfinished.path, backup.path) == 0 else {
            throw CocoaError(.fileWriteUnknown)
        }
    }

    /// When the collection was last backed up.
    public var latestBackup: Date? {
        (try? backups().last).flatMap { try? modificationDate($0) }
    }

    /// Oldest first.
    func backups() throws -> [URL] {
        try FileManager.default
            .contentsOfDirectory(at: backupFolder, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.wholeMatch(of: /collection-\d{4}-\d\d-\d\d\.sqlite/) != nil }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private func modificationDate(_ url: URL) throws -> Date {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        return attributes[.modificationDate] as? Date ?? .distantPast
    }
}
