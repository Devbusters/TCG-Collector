import CatalogueKit
import CollectionKit
import Foundation

/// The recorded prices of one printing in one currency, ready to draw.
struct PriceChart: Equatable {
    struct Point: Equatable, Identifiable {
        var date: Date
        var cents: Int
        var finish: String
        /// Points in one stretch are joined. A day that wasn't recorded, or had no price, ends it.
        var stretch: Int
        var id: String { "\(finish) \(date.timeIntervalSince1970)" }
    }

    /// What copies in the collection cost.
    struct Line: Equatable, Identifiable {
        var finish: String
        var cents: Int
        var id: String { "\(finish) \(cents)" }
    }

    /// The recorded days, oldest first.
    var days: [Date]
    /// Only where the line starts, ends or bends.
    var points: [Point] = []
    var paid: [Line]
    /// The finishes that have a price, in the game's order.
    var finishes: [String]
    private var prices: [String: [Date: Int]] = [:]

    init(series: [PriceHistory.Series], days: [Date], paid: [Line], currency: String, game: Game) {
        self.days = days
        self.paid = paid
        finishes = []
        var stretch = 0
        for finish in game.finishes.map(\.id) {
            guard let series = series.first(where: { $0.finish == finish && $0.currency == currency })
            else { continue }
            var found: [Point] = []
            var next = 0
            var price: Int?
            var previous: Date?
            for day in days {
                while next < series.changes.count, series.changes[next].date <= day {
                    price = series.changes[next].cents
                    next += 1
                }
                guard let price else {
                    previous = nil
                    continue
                }
                if previous.map({ day.timeIntervalSince($0) > Self.day * 1.5 }) ?? true { stretch += 1 }
                previous = day
                prices[finish, default: [:]][day] = price
                found.append(Point(date: day, cents: price, finish: finish, stretch: stretch))
            }
            guard !found.isEmpty else { continue }
            finishes.append(finish)
            points += found.enumerated().filter { index, point in
                guard index > 0, index < found.count - 1 else { return true }
                let (before, after) = (found[index - 1], found[index + 1])
                return before.stretch != point.stretch || after.stretch != point.stretch
                    || before.cents != point.cents || after.cents != point.cents
            }.map(\.element)
        }
    }

    /// Just one finish, because a foil can cost so much more that the other line looks flat.
    func only(_ finish: String) -> PriceChart {
        var chart = self
        chart.points.removeAll { $0.finish != finish }
        chart.paid.removeAll { $0.finish != finish }
        chart.finishes = [finish]
        return chart
    }

    private static let day: TimeInterval = 24 * 3600

    /// One day is a dot, not a chart.
    var isWorthDrawing: Bool { days.count > 1 && !points.isEmpty }

    /// Days on their own, which a line can't show.
    var lonePoints: [Point] {
        let sizes = Dictionary(grouping: points, by: \.stretch)
        return points.filter { sizes[$0.stretch]?.count == 1 }
    }

    /// In cents, with some room around the prices.
    var range: ClosedRange<Double> {
        let all = points.map(\.cents) + paid.map(\.cents)
        let (low, high) = (Double(all.min() ?? 0), Double(all.max() ?? 0))
        let room = max((high - low) * 0.1, high * 0.05, 1)
        return max(0, low - room)...(high + room)
    }

    /// The recorded day closest to a point on the chart.
    func day(nearest date: Date) -> Date? {
        days.min { abs($0.timeIntervalSince(date)) < abs($1.timeIntervalSince(date)) }
    }

    /// Nil if there was no price that day.
    func price(_ finish: String, on day: Date) -> Int? { prices[finish]?[day] }
}
