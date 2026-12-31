import Foundation
import GRDB

/// Every price seen so far, in its own file. Sources only give today's prices, so this can't be
/// downloaded again. Nothing is ever dropped from it.
///
/// Most prices stay the same from one day to the next, so only changes are saved. `recorded_day`
/// tells an unchanged price from a day that was never recorded.
public struct PriceHistory: Sendable {
    public struct Series: Sendable, Equatable {
        public var finish: String
        public var currency: String
        /// Oldest first. Each price holds until the next one.
        public var changes: [Change]
    }

    public struct Change: Sendable, Equatable {
        public var date: Date
        /// Nil from when there was no price any more.
        public var cents: Int?
    }

    public struct Summary: Sendable, Equatable {
        public var days: Int
        public var first: Date
        public var last: Date
    }

    public let file: URL
    private let database: DatabaseQueue

    /// Opens the history, creating it if there is none. A file that can't be read is left alone.
    public init(folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        file = folder.appending(path: "prices.sqlite")
        var configuration = Configuration()
        configuration.prepareDatabase { db in
            db.add(function: DatabaseFunction("packed", argumentCount: 2, pure: true) { values in
                guard let day = Int.fromDatabaseValue(values[0]) else { return nil }
                return Self.pack(day: day, cents: Int.fromDatabaseValue(values[1]))
            })
        }
        database = try DatabaseQueue(path: file.path, configuration: configuration)
        let migrator = Self.migrator
        guard try !database.read(migrator.hasBeenSuperseded) else {
            throw CatalogueError.newerPriceHistory
        }
        try migrator.migrate(database)
    }

    private static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        // Released migrations never change. Add a new one instead.
        migrator.registerMigration("1 prices") { db in
            try db.execute(sql: """
                CREATE TABLE recorded_day (
                    source TEXT NOT NULL,
                    day INTEGER NOT NULL,
                    PRIMARY KEY (source, day)
                ) WITHOUT ROWID;

                CREATE TABLE price_series (
                    source_id TEXT NOT NULL,
                    finish TEXT NOT NULL,
                    currency TEXT NOT NULL,
                    source TEXT NOT NULL,
                    changes BLOB NOT NULL,
                    PRIMARY KEY (source_id, finish, currency, source)
                ) WITHOUT ROWID;
                """)
        }
        return migrator
    }

    /// Saves the catalogue's prices under the day they are from. Does nothing if that day, or a
    /// later one, is already recorded.
    @concurrent
    public func record(_ catalogue: Catalogue) async throws {
        let source = CatalogueImporter.source
        let day = Self.day(of: catalogue.info.sourceDate)
        try await database.writeWithoutTransaction { db in
            let last = try Int.fetchOne(
                db, sql: "SELECT max(day) FROM recorded_day WHERE source = ?", arguments: [source])
            if let last, last >= day { return }

            // Read-only, because a write would otherwise lock the catalogue too, which can fail.
            try db.execute(
                sql: "ATTACH DATABASE ? AS catalogue",
                arguments: [catalogue.file.absoluteString + "?mode=ro"])
            defer { try? db.execute(sql: "DETACH DATABASE catalogue") }
            try db.inTransaction {
                // The last 4 bytes of `changes` are the latest price. The casts are needed because
                // SQLite makes text of joined blobs.
                try db.execute(sql: """
                    INSERT INTO price_series (source_id, finish, currency, source, changes)
                    SELECT printing.source_id, price.finish, price.currency, price.source,
                        packed(:day, price.cents)
                    FROM catalogue.price
                    JOIN catalogue.printing ON printing.id = price.printing_id
                    WHERE price.source = :source
                    ON CONFLICT DO UPDATE SET changes = CAST(changes || excluded.changes AS BLOB)
                        WHERE substr(changes, -4) <> substr(excluded.changes, -4)
                    """, arguments: ["day": day, "source": source])
                try db.execute(sql: """
                    UPDATE price_series SET changes = CAST(changes || packed(:day, NULL) AS BLOB)
                    WHERE source = :source AND substr(changes, -4) <> x'00000000'
                        AND NOT EXISTS (
                            SELECT 1 FROM catalogue.printing
                            JOIN catalogue.price ON price.printing_id = printing.id
                            WHERE printing.source = price_series.source
                                AND printing.source_id = price_series.source_id
                                AND price.finish = price_series.finish
                                AND price.currency = price_series.currency
                                AND price.source = price_series.source)
                    """, arguments: ["day": day, "source": source])
                try db.execute(
                    sql: "INSERT INTO recorded_day (source, day) VALUES (?, ?)",
                    arguments: [source, day])
                return .commit
            }
        }
    }

    /// The price history of one printing, by the source's ID.
    public func series(ofPrinting id: String) async throws -> [Series] {
        try await database.read { db in
            try Row.fetchAll(db, sql: """
                SELECT finish, currency, changes FROM price_series
                WHERE source_id = ? AND source = ? ORDER BY finish, currency
                """, arguments: [id, CatalogueImporter.source]).map {
                    Series(finish: $0["finish"], currency: $0["currency"],
                           changes: Self.unpack($0["changes"]))
                }
        }
    }

    /// The days prices were recorded on, oldest first. Prices on other days aren't known.
    public func recordedDays() async throws -> [Date] {
        try await database.read { db in
            try Int.fetchAll(
                db, sql: "SELECT day FROM recorded_day WHERE source = ? ORDER BY day",
                arguments: [CatalogueImporter.source]).map(Self.date)
        }
    }

    /// Nil until something is recorded.
    public func summary() async throws -> Summary? {
        try await database.read { db in
            let row = try Row.fetchOne(
                db, sql: "SELECT count(DISTINCT day) AS days, min(day) AS first, max(day) AS last FROM recorded_day")!
            guard let first: Int = row["first"], let last: Int = row["last"] else { return nil }
            return Summary(days: row["days"], first: Self.date(of: first), last: Self.date(of: last))
        }
    }

    // MARK: - Format

    // Each change is 6 bytes, big-endian: 2 for the day, counted from 1 January 2020 UTC, then
    // 4 for the price in cents plus one. Zero means there was no price.

    private static let dayZero = 1_577_836_800.0
    private static let secondsPerDay = 86_400.0

    /// Shows the dates here as the day they stand for, whatever the Mac's time zone.
    public static let dayStyle = Date.FormatStyle(date: .long, time: .omitted, timeZone: .gmt)

    static func day(of date: Date) -> Int {
        Int(((date.timeIntervalSince1970 - dayZero) / secondsPerDay).rounded(.down))
    }

    static func date(of day: Int) -> Date {
        Date(timeIntervalSince1970: dayZero + Double(day) * secondsPerDay)
    }

    static func pack(day: Int, cents: Int?) -> Data {
        let day = UInt16(clamping: day)
        let price = cents.map { UInt32(clamping: $0 + 1) } ?? 0
        return Data([UInt8(day >> 8), UInt8(day & 0xFF)]
            + [24, 16, 8, 0].map { UInt8((price >> $0) & 0xFF) })
    }

    static func unpack(_ data: Data) -> [Change] {
        let bytes = [UInt8](data)
        return stride(from: 0, to: bytes.count - 5, by: 6).map { start in
            let day = Int(bytes[start]) << 8 | Int(bytes[start + 1])
            let price = bytes[(start + 2)..<(start + 6)].reduce(0) { $0 << 8 | Int($1) }
            return Change(date: date(of: day), cents: price == 0 ? nil : price - 1)
        }
    }
}
