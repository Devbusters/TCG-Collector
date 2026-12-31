import CatalogueKit
import CollectionKit
import SwiftUI

struct FinanceView: View {
    @Bindable var model: FinanceModel
    var showDetails: (Printing) -> Void

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 16) {
                    Picker("Cards", selection: $model.scope) {
                        ForEach(FinanceModel.Scope.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    Picker("Period", selection: $model.period) {
                        ForEach(FinanceModel.Period.allCases) { Text($0.name).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    Spacer()
                    Picker("Rank by", selection: $model.rank) {
                        ForEach(FinanceModel.Rank.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .fixedSize()
                    Picker("Worth at least", selection: $model.minimum) {
                        ForEach(FinanceModel.minimums, id: \.self) { cents in
                            Text(cents == 0 ? "Any price" : model.session.currency.format(cents) as String).tag(cents)
                        }
                    }
                    .fixedSize()
                    .help("What the card was worth at the start or at the end")
                }
                Text(caption).font(.footnote).foregroundStyle(.secondary)
            }
            .padding()
            Divider()
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .task(id: model.source) { await model.refresh() }
    }

    private var caption: String {
        guard let days = model.days else { return "Market movers" }
        return "Prices on \(days.to.dayText) compared with \(days.from.dayText). Estimates from Cardmarket and TCGplayer. Prices that look unreliable are left out."
    }

    @ViewBuilder private var content: some View {
        if let problem = model.problem {
            ContentUnavailableView("Couldn't compare prices", systemImage: "exclamationmark.triangle",
                                   description: Text(problem))
        } else if !model.hasLoaded {
            ProgressView()
        } else if model.days == nil {
            ContentUnavailableView {
                Label("No earlier prices yet", systemImage: "chart.line.uptrend.xyaxis")
            } description: {
                Text(model.offersPastPrices ? "Add the last 90 days from MTGJSON, about 50 MB, or update on another day."
                     : "Update the prices on another day to see what changed.")
                if let problem = model.fillProblem { Text(problem) }
            } actions: {
                if model.offersPastPrices {
                    Button("Add the Last 90 Days") { Task { await model.addPastPrices() } }
                        .disabled(model.isFilling)
                }
            }
        } else {
            HStack(spacing: 0) {
                list("Going up", "arrow.up.right", model.rising)
                Divider()
                list("Going down", "arrow.down.right", model.falling)
            }
        }
    }

    private func list(_ title: String, _ symbol: String, _ rows: [FinanceModel.Row]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Label(title, systemImage: symbol).font(.headline).padding(.horizontal).padding(.vertical, 10)
            Divider()
            if rows.isEmpty {
                ContentUnavailableView(
                    "Nothing here", systemImage: symbol,
                    description: Text("No card matches. Try a longer period or a lower price."))
            } else {
                List(rows, selection: $model.selection) { row in
                    MoveRow(row: row, session: model.session, rank: model.rank).tag(row.id)
                }
                .contextMenu(forSelectionType: String.self) { ids in
                    if let row = rows.first(where: { ids.contains($0.id) }) {
                        Button("Card Details") { showDetails(row.printing) }
                    }
                } primaryAction: { ids in
                    if let row = rows.first(where: { ids.contains($0.id) }) { showDetails(row.printing) }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

private struct MoveRow: View {
    var row: FinanceModel.Row
    var session: CollectionSession
    var rank: FinanceModel.Rank

    var body: some View {
        let move = row.move, currency = session.currency
        let percentage = abs(move.fraction).formatted(.percent.precision(.fractionLength(0)))
        let amount = currency.format(abs(move.change)) as String
        let (main, other) = rank == .percentage ? (percentage, amount) : (amount, percentage)
        HStack(spacing: 10) {
            CardImage(printing: row.printing).frame(width: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.printing.name).lineLimit(1)
                Text(["\(row.printing.setCode.uppercased()) \(row.printing.collectorNumber)",
                      move.finish == "nonfoil" ? nil : session.game.name(ofFinish: move.finish),
                      row.owned > 0 ? "\(row.owned) owned" : nil].compactMap { $0 }.joined(separator: ", "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Text("\(currency.format(move.before) as String) → \(currency.format(move.now) as String)")
                    .font(.caption).lineLimit(1)
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 2) {
                HStack(spacing: 3) {
                    Image(systemName: move.change > 0 ? "arrow.up" : "arrow.down")
                        .foregroundStyle(move.change > 0 ? .green : .red)
                    Text(main)
                }
                .fontWeight(.semibold)
                Text(other).font(.caption).foregroundStyle(.secondary)
            }
        }
        .monospacedDigit()
        .padding(.vertical, 3)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(row.printing.name), \(row.printing.setName), \(move.change > 0 ? "up" : "down") \(percentage), from \(currency.format(move.before) as String) to \(currency.format(move.now) as String)")
    }
}
