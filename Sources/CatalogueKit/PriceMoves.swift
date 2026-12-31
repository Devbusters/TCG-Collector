import Foundation
import GRDB

/// How one printing's price in one finish changed between two days.
public struct PriceMove: Identifiable, Sendable, Equatable {
    public var printingID: String
    public var finish: String
    /// In cents.
    public var before: Int
    public var now: Int

    public var id: String { "\(printingID) \(finish)" }
    public var change: Int { now - before }
    public var fraction: Double { Double(change) / Double(before) }
}

/// Every price that changed between two days.
public struct PriceMoves: Sendable, Equatable {
    public var from: Date
    public var to: Date
    public var moves: [PriceMove]
}

extension PriceHistory {
    /// Cardmarket gives this little for a card nobody is selling, so it says nothing about value.
    static let standInPrice = 2
    /// How far apart two sources can be on the same day and still be about the same thing.
    static let tolerance = 0.05

    /// Compares the latest day with the one this many days earlier, or the nearest before that.
    /// If the history doesn't go back that far, it starts from the first day there is.
    /// - Returns: nil with fewer than two days of prices.
    @concurrent
    public func moves(over span: Int, currency: String) async throws -> PriceMoves? {
        try await database.read { db in
            let days = try Self.days(in: db)
            guard let end = days.last,
                  let start = days.last(where: { $0.day <= end.day - span }) ?? days.first,
                  start.day < end.day else { return nil }
            // When the two days are from different sources, a card only counts if both agree on it.
            // Otherwise the difference between them would look like a change.
            let shared: Int? = start.source == end.source ? nil : try Int.fetchOne(db, sql: """
                SELECT max(day) FROM recorded_day WHERE source = ? AND day <= ?
                    AND day IN (SELECT day FROM recorded_day WHERE source = ?)
                """, arguments: [start.source, end.day, end.source])

            var moves: [PriceMove] = []
            var id = "", finish = ""
            var before, now, sharedBefore, sharedNow: Int?
            func finishSeries() {
                guard let before, let now, before != now,
                      min(before, now) > Self.standInPrice else { return }
                if shared != nil {
                    guard let sharedBefore, let sharedNow,
                          Double(abs(sharedBefore - sharedNow))
                            <= Self.tolerance * Double(max(sharedBefore, sharedNow)) else { return }
                }
                moves.append(PriceMove(printingID: id, finish: finish, before: before, now: now))
            }
            let rows = try Row.fetchCursor(db, sql: """
                SELECT source_id, finish, source, changes FROM price_series
                WHERE currency = ? ORDER BY source_id, finish
                """, arguments: [currency])
            while let row = try rows.next() {
                let (itsID, itsFinish, source): (String, String, String) = (row[0], row[1], row[2])
                if itsID != id || itsFinish != finish {
                    finishSeries()
                    (id, finish) = (itsID, itsFinish)
                    (before, now, sharedBefore, sharedNow) = (nil, nil, nil, nil)
                }
                try row.withUnsafeData(atIndex: 3) { changes in
                    guard let changes else { return }
                    if source == start.source {
                        before = Self.price(on: start.day, in: changes)
                        if let shared { sharedBefore = Self.price(on: shared, in: changes) }
                    }
                    if source == end.source {
                        now = Self.price(on: end.day, in: changes)
                        if let shared { sharedNow = Self.price(on: shared, in: changes) }
                    }
                }
            }
            finishSeries()
            return PriceMoves(from: Self.date(of: start.day), to: Self.date(of: end.day), moves: moves)
        }
    }

    /// Reads one day from packed changes, without unpacking the rest.
    static func price(on day: Int, in changes: Data) -> Int? {
        changes.withUnsafeBytes { bytes in
            var (low, high) = (0, bytes.count / 6)
            while low < high { // finds the first change after that day
                let middle = (low + high) / 2
                let its = Int(bytes[middle * 6]) << 8 | Int(bytes[middle * 6 + 1])
                if its <= day { low = middle + 1 } else { high = middle }
            }
            guard low > 0 else { return nil }
            let start = (low - 1) * 6 + 2
            let price = (start..<start + 4).reduce(0) { $0 << 8 | Int(bytes[$1]) }
            return price == 0 ? nil : price - 1
        }
    }
}
