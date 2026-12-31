import CatalogueKit
import CollectionKit
import Foundation
import Observation

/// One card with every printing of it, looking at one printing at a time.
@MainActor @Observable
final class CardDetailModel: Identifiable {
    let session: CollectionSession
    let priceDate: Date
    private(set) var printings: [CataloguedCard] = []
    /// Nil until it's read.
    private(set) var rules: CardRules?
    private var flavor: (printing: String, texts: [String])?
    private(set) var problem: String?
    /// The ID of the printing being looked at.
    var selection: String?

    /// The finish picked for the price chart, if any.
    var chartFinish: String?

    private let start: Printing
    private let catalogue: Catalogue
    private let history: PriceHistory?
    private let fill: (() async -> String?)?
    /// Whether past prices can be added and never were.
    private(set) var offersPastPrices = false
    private(set) var isFilling = false
    private(set) var fillProblem: String?
    private var recorded: (printing: String, days: [Date], series: [PriceHistory.Series])?

    init(
        printing: Printing, catalogue: Catalogue, history: PriceHistory?, session: CollectionSession,
        fillHistory: (() async -> String?)? = nil
    ) {
        fill = fillHistory
        self.history = history
        start = printing
        selection = printing.id
        priceDate = catalogue.info.sourceDate
        self.catalogue = catalogue
        self.session = session
    }

    var name: String { start.name }

    /// Shown at once from what opened the details, then with prices once they're loaded.
    var printing: Printing { current?.printing ?? start }
    var current: CataloguedCard? { printings.first { $0.id == selection } }

    func load() async {
        guard printings.isEmpty else { return }
        do {
            printings = try await catalogue.printings(ofCard: start.cardID)
            rules = try await catalogue.rules(ofCard: start.cardID)
        } catch {
            problem = error.localizedDescription
        }
    }

    func owned(_ printing: Printing) -> Int { session.owned[printing.id] ?? 0 }

    var ownedOfAll: Int { printings.reduce(0) { $0 + owned($1.printing) } }

    /// The copies owned of the printing being looked at.
    var entries: [CollectionEntry] {
        _ = session.revision // so the view updates when the collection does
        return (try? session.entries(ofPrinting: printing.id)) ?? []
    }

    /// Reads what belongs to the printing being looked at.
    func loadPrinting() async {
        let id = printing.id
        if let texts = try? await catalogue.flavorText(ofPrinting: id), id == printing.id {
            flavor = (id, texts)
        }
        await loadHistory()
    }

    var flavorText: [String] { flavor?.printing == printing.id ? flavor!.texts : [] }

    /// Reads the recorded prices of the printing being looked at.
    func loadHistory() async {
        let id = printing.id
        guard let history, recorded?.printing != id,
              let days = try? await history.recordedDays(),
              let series = try? await history.series(ofPrinting: id), id == printing.id
        else { return }
        recorded = (id, days, series)
        let isFilled = try? await history.isFilled()
        offersPastPrices = fill != nil && isFilled == false
    }

    func addPastPrices() async {
        guard let fill, !isFilling else { return }
        isFilling = true
        fillProblem = await fill()
        recorded = nil
        await loadHistory()
        isFilling = false
    }

    /// Nil until it's read.
    var chart: PriceChart? {
        guard let recorded, recorded.printing == printing.id else { return nil }
        let currency = session.currency.rawValue
        var paid: [PriceChart.Line] = []
        for entry in entries where entry.details.paid?.currency == currency {
            let line = PriceChart.Line(finish: entry.details.finish, cents: entry.details.paid!.cents)
            if !paid.contains(line) { paid.append(line) }
        }
        return PriceChart(series: recorded.series, days: recorded.days, paid: paid,
                          currency: currency, game: session.game)
    }

    /// The price of the first finish that has one, to compare printings by.
    func priceSummary(_ card: CataloguedCard) -> String {
        card.firstPrice(game: session.game, currency: session.currency)?
            .text(game: session.game, currency: session.currency) ?? "No price"
    }
}
