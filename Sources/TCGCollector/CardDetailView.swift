import CatalogueKit
import CollectionKit
import SwiftUI

enum DetailTab: String, CaseIterable, Identifiable {
    case card = "Card", rulings = "Rulings", prices = "Prices", printings = "Printings"
    var id: Self { self }
}

struct CardDetailView: View {
    @Bindable var model: CardDetailModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 20) {
                images
                VStack(alignment: .leading, spacing: 14) {
                    heading
                    tabs
                    tab.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
                .frame(width: 400)
            }
            .padding(20)
            Divider()
            HStack {
                Text("Prices are estimates from Scryfall, \(model.priceDate.dayText). They don't allow for condition or language.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding()
        }
        .frame(height: 650)
        .task { await model.load() }
        .task(id: model.selection) { await model.loadPrinting() }
    }

    private var images: some View {
        let faces = max(1, model.printing.images.count)
        return HStack(spacing: 12) {
            ForEach(0..<faces, id: \.self) { face in
                CardImage(printing: model.printing, face: face, isLarge: true)
                    .frame(width: faces == 1 ? 390 : 290)
            }
        }
    }

    private var tabs: some View {
        @Bindable var session = model.session
        return Picker("Show", selection: $session.detailTab) {
            ForEach(DetailTab.allCases) { tab in
                let count = switch tab {
                case .rulings: model.rules?.rulings.count
                case .printings: model.printings.isEmpty ? nil : model.printings.count
                default: Int?.none
                }
                Text(count.map { "\(tab.rawValue) (\($0))" } ?? tab.rawValue).tag(tab)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
    }

    @ViewBuilder private var tab: some View {
        switch model.session.detailTab {
        case .card:
            if let rules = model.rules {
                CardRulesView(rules: rules, flavorText: model.flavorText)
            } else {
                loadingOrProblem
            }
        case .rulings:
            if let rules = model.rules { RulingsView(rulings: rules.rulings) } else { loadingOrProblem }
        case .prices:
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    prices
                    owned
                    if let chart = model.chart {
                        Divider()
                        PriceChartView(chart: chart, finish: $model.chartFinish, currency: model.session.currency,
                                       game: model.session.game)
                            .id(model.printing.id) // so what's pointed at doesn't carry over
                    }
                    if model.offersPastPrices || model.isFilling {
                        HStack {
                            Button("Add the Last 90 Days") { Task { await model.addPastPrices() } }
                                .disabled(model.isFilling)
                            if model.isFilling {
                                ProgressView().controlSize(.small)
                                Text("You can close this meanwhile").foregroundStyle(.secondary)
                            }
                        }
                        Text("Downloads about 50 MB from MTGJSON, for every card at once.")
                            .font(.footnote).foregroundStyle(.secondary)
                        if let problem = model.fillProblem, !model.isFilling {
                            Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        case .printings:
            printings
        }
    }

    @ViewBuilder private var loadingOrProblem: some View {
        if let problem = model.problem {
            Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
    }

    private var heading: some View {
        let printing = model.printing
        return VStack(alignment: .leading, spacing: 3) {
            Text(model.name).font(.title2.bold())
            Text("\(printing.setName), \(printing.setCode.uppercased()) \(printing.collectorNumber)")
            Text([printing.rarity.capitalized, printing.artist.map { "Art by \($0)" }]
                .compactMap { $0 }.joined(separator: ". "))
                .foregroundStyle(.secondary)
            Text(ownedSummary).foregroundStyle(.secondary)
        }
        .textSelection(.enabled)
    }

    @ViewBuilder private var prices: some View {
        if let card = model.current {
            let currency = model.session.currency
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 4) {
                ForEach(model.session.game.finishes.filter { card.printing.finishes.contains($0.id) }) { finish in
                    let price = card.price(finish: finish.id, currency: currency.rawValue)
                    GridRow {
                        Text(finish.name)
                        Text(currency.format(price))
                            .font(.title3.monospacedDigit().weight(price == nil ? .regular : .semibold))
                            .foregroundStyle(price == nil ? .secondary : .primary)
                    }
                }
            }
        } else if let problem = model.problem {
            Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
    }

    /// Shown above every tab, so the price and count are always in view.
    private var ownedSummary: String {
        let price = model.current.map(model.priceSummary)
        let owned = model.owned(model.printing)
        return [price, owned > 0 ? "\(owned) owned" : "Not owned"].compactMap { $0 }.joined(separator: ". ")
    }

    private var owned: some View {
        let entries = model.entries
        let game = model.session.game
        return VStack(alignment: .leading, spacing: 3) {
            if entries.isEmpty {
                Text("You don't own this printing.").foregroundStyle(.secondary)
            }
            ForEach(entries) { entry in
                HStack {
                    Text("You own \(entry.quantity): \(game.name(ofCondition: entry.details.condition)), \(game.name(ofLanguage: entry.details.language)), \(game.name(ofFinish: entry.details.finish))\(paid(entry))")
                    if let change = PriceChange(
                        paid: entry.details.paid, card: model.current, finish: entry.details.finish) {
                        PriceChangeLabel(change: change)
                    }
                }
            }
        }
    }

    private func paid(_ entry: CollectionEntry) -> String {
        let place = entry.details.place.isEmpty ? "" : ", in \(entry.details.place)"
        guard let paid = entry.details.paid, let currency = Currency(rawValue: paid.currency)
        else { return place }
        return ", paid \(currency.format(paid.cents) as String)\(place)"
    }

    private var printings: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("\(model.ownedOfAll) owned across every printing").foregroundStyle(.secondary)
            ScrollViewReader { scroll in
                List(model.printings, selection: $model.selection) { card in
                    let owned = model.owned(card.printing)
                    HStack {
                        VStack(alignment: .leading) {
                            Text(card.printing.setName).lineLimit(1)
                            Text("\(card.printing.setCode.uppercased()) \(card.printing.collectorNumber), \(String(card.printing.releasedAt.prefix(4)))")
                                .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                        }
                        Spacer()
                        VStack(alignment: .trailing) {
                            Text(model.priceSummary(card)).monospacedDigit()
                            Text(owned > 0 ? "\(owned) owned" : "Not owned")
                                .font(.caption.weight(owned > 0 ? .semibold : .regular))
                                .foregroundStyle(owned > 0 ? .primary : .secondary)
                        }
                    }
                    .tag(card.id)
                }
                .task(id: model.printings.count) {
                    // The rows have to be in place before the list can scroll to one.
                    try? await Task.sleep(for: .milliseconds(50))
                    if let selection = model.selection { scroll.scrollTo(selection, anchor: .center) }
                }
            }
        }
    }
}
