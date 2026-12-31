import Foundation
import GRDB

// Days this Mac didn't record are filled in from MTGJSON. They're kept as a source of their own,
// so a recorded price is never changed.
extension PriceHistory {
    public enum FillProgress: Sendable, Equatable {
        case downloading(fraction: Double)
        case reading(fraction: Double)
        case saving
    }

    static let pastSource = "mtgjson"
    /// How many days MTGJSON keeps, today included.
    static let pastDays = 90

    /// Whether past prices were ever filled in.
    public func isFilled() async throws -> Bool {
        try await lastFilledDay() != nil
    }

    private func lastFilledDay() async throws -> Int? {
        try await database.read { db in
            try Int.fetchOne(
                db, sql: "SELECT max(day) FROM recorded_day WHERE source = ?", arguments: [Self.pastSource])
        }
    }

    /// Whether there are missing days that MTGJSON may have. Days it had no prices for the last
    /// time aren't asked for again.
    public func hasMissingDays(now: Date = .now) async throws -> Bool {
        // Today's prices may not be there yet.
        let yesterday = Self.day(of: now) - 1
        let first = max(yesterday - Self.pastDays + 2, (try await lastFilledDay() ?? -1) + 1)
        guard first <= yesterday else { return false }
        let known = try await database.read { db in
            try Int.fetchOne(
                db, sql: "SELECT count(DISTINCT day) FROM recorded_day WHERE day BETWEEN ? AND ?",
                arguments: [first, yesterday])!
        }
        return known <= yesterday - first
    }

    /// Downloads the last 90 days of prices and adds the days that are missing.
    /// - Returns: how many days were added.
    public func fill(
        using mtgjson: MTGJSONClient, ids: PriceIDs, catalogue: Catalogue,
        progress: @escaping @Sendable (FillProgress) -> Void
    ) async throws -> Int {
        progress(.downloading(fraction: 0))
        let file = try await mtgjson.pastPrices { progress(.downloading(fraction: $0)) }
        defer { try? FileManager.default.removeItem(at: file) }
        return try await fill(from: file, ids: ids, catalogue: catalogue, progress: progress)
    }

    /// - Parameter file: MTGJSON's AllPrices, as .xz.
    @concurrent
    func fill(
        from file: URL, ids: PriceIDs, catalogue: Catalogue,
        progress: @escaping @Sendable (FillProgress) -> Void = { _ in }
    ) async throws -> Int {
        progress(.reading(fraction: 0))
        let printings = try await catalogue.database.read { db in
            try String.fetchAll(
                db, sql: "SELECT source_id FROM printing WHERE source = ? ORDER BY source_id",
                arguments: [CatalogueImporter.source])
        }
        // Reading takes much longer than saving, so the history isn't locked for it.
        var percent = 0
        let past = try PastPrices(file, places: ids.places(of: printings)) { fraction in
            guard Int(fraction * 100) > percent else { return }
            percent = Int(fraction * 100)
            progress(.reading(fraction: fraction))
        }
        progress(.saving)
        return try await database.write { try Self.add(past, printings: printings, in: $0) }
    }

    private static func add(_ past: PastPrices, printings: [String], in db: Database) throws -> Int {
        let recorded = Set(try Int.fetchAll(db, sql: "SELECT DISTINCT day FROM recorded_day"))
        let filled = try Int.fetchAll(
            db, sql: "SELECT day FROM recorded_day WHERE source = ? ORDER BY day", arguments: [pastSource])
        let missing = past.days.filter { !recorded.contains($0) }
        // The newest day is always kept, because it tells how far MTGJSON was asked.
        let new = missing + (past.days.last.map { missing.contains($0) || filled.contains($0) ? [] : [$0] } ?? [])
        guard !new.isEmpty else { return 0 }

        // Every series that's there changes too, if only to say that it has no price any more.
        var old: [PastPrices.Key: Data] = [:]
        if !filled.isEmpty {
            let places = Dictionary(uniqueKeysWithValues: printings.enumerated().map { ($1, Int32($0)) })
            let rows = try Row.fetchCursor(db, sql: """
                SELECT source_id, finish, currency, changes FROM price_series WHERE source = ?
                """, arguments: [pastSource])
            while let row = try rows.next() {
                // A printing that left the catalogue keeps what it has.
                guard let printing = places[row[0]],
                      let finish = PastPrices.finishes.firstIndex(of: row[1]),
                      let currency = PastPrices.currencies.firstIndex(of: row[2]) else { continue }
                old[.init(printing: printing, finish: UInt8(finish), currency: UInt8(currency))] = row[3]
            }
        }
        let save = try db.makeStatement(sql: """
            INSERT OR REPLACE INTO price_series (source_id, finish, currency, source, changes)
            VALUES (?, ?, ?, '\(pastSource)', ?)
            """)
        // In the table's own order, which is much faster to write.
        let keys = Set(past.series.keys).union(old.keys).sorted {
            ($0.printing, $0.finishName, $0.currencyName) < ($1.printing, $1.finishName, $1.currencyName)
        }
        for key in keys {
            let changes = combine(
                old[key].map(unpackDays) ?? [], on: filled, with: past.series[key] ?? [], on: new)
            if changes.isEmpty || changes == old[key] { continue }
            try save.execute(arguments: [
                printings[Int(key.printing)], key.finishName, key.currencyName, changes,
            ])
        }
        for day in new {
            try db.execute(
                sql: "INSERT INTO recorded_day (source, day) VALUES (?, ?)", arguments: [pastSource, day])
        }
        return missing.count
    }

    /// Joins the prices of two lists of days into one list of changes. All are oldest first.
    /// - Parameters:
    ///   - changes: each holds until the next.
    ///   - prices: one for each day that has a price.
    static func combine(
        _ changes: [(day: Int, cents: Int?)], on oldDays: [Int],
        with prices: [PastPrices.Price], on newDays: [Int]
    ) -> Data {
        var result = Data()
        var last: Int?
        var (change, price, old, new) = (0, 0, 0, 0)
        while old < oldDays.count || new < newDays.count {
            let isNew = old == oldDays.count || new < newDays.count && newDays[new] < oldDays[old]
            let day = isNew ? newDays[new] : oldDays[old]
            var cents: Int?
            if isNew {
                new += 1
                while price < prices.count, prices[price].day < day { price += 1 }
                if price < prices.count, prices[price].day == day { cents = Int(prices[price].cents) }
            } else {
                old += 1
                while change < changes.count, changes[change].day <= day { change += 1 }
                cents = change > 0 ? changes[change - 1].cents : nil
            }
            if cents != last { result.append(pack(day: day, cents: cents)) }
            last = cents
        }
        return result
    }
}
