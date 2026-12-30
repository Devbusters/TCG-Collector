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
    private(set) var problem: String?
    /// The ID of the printing being looked at.
    var selection: String?

    private let start: Printing
    private let catalogue: Catalogue

    init(printing: Printing, catalogue: Catalogue, session: CollectionSession) {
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
        } catch {
            problem = error.localizedDescription
        }
    }

    func owned(_ printing: Printing) -> Int { session.owned[printing.id] ?? 0 }

    var ownedOfAll: Int { printings.reduce(0) { $0 + owned($1.printing) } }

    /// The copies owned of the printing being looked at.
    var entries: [CollectionEntry] {
        _ = session.revision // so the view updates when the collection does
        return ((try? session.entries()) ?? []).filter {
            $0.card.source == session.source && $0.card.sourceID == printing.id
        }
    }

    /// The price of the first finish that has one, to compare printings by.
    func priceSummary(_ card: CataloguedCard) -> String {
        for finish in session.game.finishes where card.printing.finishes.contains(finish.id) {
            if let cents = card.price(finish: finish.id, currency: session.currency.rawValue) {
                let price = session.currency.format(cents) as String
                return finish.id == "nonfoil" ? price : "\(price) \(finish.name.lowercased())"
            }
        }
        return "No price"
    }
}
