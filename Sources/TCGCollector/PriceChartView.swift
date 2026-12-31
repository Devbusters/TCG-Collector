import CatalogueKit
import Charts
import CollectionKit
import SwiftUI

struct PriceChartView: View {
    private let all: PriceChart
    private let chart: PriceChart
    private let currency: Currency
    private let game: Game
    @Binding private var finish: String?
    @State private var pointed: Date?

    /// - Parameter finish: the one to show. Nil shows the one that's owned, or else the first.
    init(chart: PriceChart, finish: Binding<String?>, currency: Currency, game: Game) {
        all = chart
        _finish = finish
        self.currency = currency
        self.game = game
        let wanted = [finish.wrappedValue, chart.paid.first?.finish].compactMap { $0 }
            .first(where: chart.finishes.contains) ?? chart.finishes.first
        self.chart = wanted.map(chart.only) ?? chart
    }

    private var day: Date? { pointed.flatMap(chart.day(nearest:)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text("Price history").font(.headline)
                Spacer()
                if all.isWorthDrawing, all.finishes.count > 1 {
                    Picker("Finish", selection: Binding { chart.finishes.first } set: { finish = $0 }) {
                        ForEach(all.finishes, id: \.self) { Text(name($0)).tag(Optional($0)) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .controlSize(.small)
                    .fixedSize()
                }
            }
            Text(caption).font(.caption).foregroundStyle(.secondary).monospacedDigit()
            if chart.isWorthDrawing { drawing.frame(height: 150) }
        }
    }

    private var caption: String {
        guard chart.isWorthDrawing, let first = chart.days.first else {
            guard let first = chart.days.first, !chart.points.isEmpty else { return "No prices recorded" }
            return "Starts \(text(first)). The chart needs a second day."
        }
        guard let day else { return "Since \(text(first))" }
        let prices = chart.finishes.compactMap { finish in
            chart.price(finish, on: day).map {
                FinishPrice(finish: finish, cents: $0).text(game: game, currency: currency)
            }
        }
        return "\(text(day)): \(prices.isEmpty ? "No price" : prices.joined(separator: ", "))"
    }

    private func text(_ date: Date) -> String { date.formatted(PriceHistory.dayStyle) }
    private func name(_ finish: String) -> String { game.name(ofFinish: finish) }

    private var drawing: some View {
        Chart {
            ForEach(chart.points) { point in
                LineMark(x: .value("Day", point.date), y: .value("Price", Double(point.cents)),
                         series: .value("Stretch", point.stretch))
            }
            ForEach(chart.lonePoints) { point in
                PointMark(x: .value("Day", point.date), y: .value("Price", Double(point.cents)))
                    .symbolSize(25)
            }
            ForEach(chart.paid) { line in
                RuleMark(y: .value("Paid", Double(line.cents)))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    .foregroundStyle(.secondary)
                    .annotation(position: .top, alignment: .leading, spacing: 1) {
                        Text("Paid \(currency.format(line.cents) as String)")
                            .font(.caption2).foregroundStyle(.secondary)
                            .padding(.horizontal, 2)
                            .background(.background.opacity(0.8))
                    }
            }
            if let day {
                RuleMark(x: .value("Day", day)).foregroundStyle(.secondary.opacity(0.5))
            }
        }
        .chartXScale(domain: chart.days.first!...chart.days.last!)
        .chartYScale(domain: chart.range)
        .chartYAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let cents = value.as(Double.self) { Text(currency.format(Int(cents.rounded())) as String) }
                }
            }
        }
        .chartXSelection(value: $pointed)
        // Recorded days are UTC days, whatever the Mac's time zone.
        .environment(\.timeZone, .gmt)
        .accessibilityLabel("Price history. \(caption)")
    }
}
