import CatalogueKit
import CollectionKit
import Foundation
import Observation

/// Which cards' prices went up or down the most.
@MainActor @Observable
final class FinanceModel {
    enum Scope: String, CaseIterable, Identifiable {
        case owned = "My Collection", all = "All Cards"
        var id: Self { self }
    }

    enum Period: Int, CaseIterable, Identifiable {
        case day = 1, week = 7, month = 30, quarter = 90
        var id: Self { self }
        var name: String { self == .day ? "1 day" : "\(rawValue) days" }
    }

    enum Rank: String, CaseIterable, Identifiable {
        case percentage = "Percentage", amount = "Amount"
        var id: Self { self }
    }

    struct Row: Identifiable, Equatable {
        var move: PriceMove
        var printing: Printing
        var owned: Int
        var id: String { move.id }
    }

    struct Source: Equatable {
        var revision: Int
        var historyVersion: Int
        var catalogueDate: Date
        var currency: Currency
        var period: Period
        var scope: Scope
        var rank: Rank
        var minimum: Int
    }

    static let minimums = [0, 100, 500, 2000]
    static let rowsShown = 50

    let session: CollectionSession
    var scope: Scope { didSet { settings.set(scope.rawValue, forKey: "moversScope") } }
    var period: Period { didSet { settings.set(String(period.rawValue), forKey: "moversPeriod") } }
    var rank: Rank { didSet { settings.set(rank.rawValue, forKey: "moversRank") } }
    /// The price a card must have had on one of the two days, in cents.
    var minimum: Int { didSet { settings.set(String(minimum), forKey: "moversMinimum") } }

    private(set) var rising: [Row] = []
    private(set) var falling: [Row] = []
    /// The two days that are compared. Nil if there aren't two yet.
    private(set) var days: (from: Date, to: Date)?
    private(set) var hasLoaded = false
    private(set) var problem: String?
    /// Whether past prices can be added and never were.
    private(set) var offersPastPrices = false
    private(set) var isFilling = false
    private(set) var fillProblem: String?
    var selection: String?

    var history: PriceHistory?
    var fill: (() async -> String?)?
    private var historyVersion = 0
    private var catalogue: Catalogue
    private let settings: UserDefaults
    /// Kept, because choosing what to show doesn't change them.
    private var known: (historyVersion: Int, currency: Currency, period: Period, moves: PriceMoves?)?

    init(catalogue: Catalogue, session: CollectionSession, settings: UserDefaults) {
        self.catalogue = catalogue
        self.session = session
        self.settings = settings
        scope = settings.string(forKey: "moversScope").flatMap(Scope.init) ?? .owned
        period = settings.string(forKey: "moversPeriod").flatMap(Int.init).flatMap(Period.init) ?? .week
        rank = settings.string(forKey: "moversRank").flatMap(Rank.init) ?? .percentage
        let saved = settings.string(forKey: "moversMinimum").flatMap(Int.init)
        minimum = saved.flatMap { Self.minimums.contains($0) ? $0 : nil } ?? 100
    }

    func use(_ new: Catalogue) { catalogue = new }

    /// Call this whenever days were added to the history.
    func pricesChanged() { historyVersion += 1 }

    var source: Source {
        Source(revision: session.revision, historyVersion: historyVersion,
               catalogueDate: catalogue.info.sourceDate, currency: session.currency,
               period: period, scope: scope, rank: rank, minimum: minimum)
    }

    /// Works out the lists. Run it whenever `source` changes.
    func refresh() async {
        guard let history else { return } // comes with the next change of `source`
        let source = source
        do {
            if known?.historyVersion != source.historyVersion || known?.currency != source.currency
                || known?.period != source.period {
                let moves = try await history.moves(over: source.period.rawValue, currency: source.currency.rawValue)
                try Task.checkCancellation()
                known = (source.historyVersion, source.currency, source.period, moves)
            }
            let isFilled = try await history.isFilled()
            offersPastPrices = fill != nil && !isFilled
            var owned: [String: Int] = [:]
            for entry in try session.entries() {
                owned["\(entry.card.sourceID) \(entry.details.finish)", default: 0] += entry.quantity
            }
            let moves = (known?.moves?.moves ?? []).filter {
                max($0.before, $0.now) >= source.minimum && (source.scope == .all || owned[$0.id] != nil)
            }
            // A few more than shown, as some may have left the catalogue.
            let up = Self.top(moves.filter { $0.change > 0 }, by: source.rank)
            let down = Self.top(moves.filter { $0.change < 0 }, by: source.rank)
            let found = try await catalogue.printings(withIDs: Array(Set((up + down).map(\.printingID))))
            try Task.checkCancellation()
            let printings = Dictionary(uniqueKeysWithValues: found.map { ($0.id, $0) })
            func rows(_ moves: [PriceMove]) -> [Row] {
                Array(moves.compactMap { move in
                    printings[move.printingID].map { Row(move: move, printing: $0, owned: owned[move.id] ?? 0) }
                }.prefix(Self.rowsShown))
            }
            (rising, falling) = (rows(up), rows(down))
            days = known?.moves.map { ($0.from, $0.to) }
            problem = nil
            if let selection, !(rising + falling).contains(where: { $0.id == selection }) { self.selection = nil }
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            problem = error.localizedDescription
        }
        hasLoaded = true
    }

    private static func top(_ moves: [PriceMove], by rank: Rank) -> [PriceMove] {
        func size(_ move: PriceMove) -> Double {
            rank == .amount ? Double(abs(move.change)) : abs(move.fraction)
        }
        return Array(moves.sorted {
            let (a, b) = (size($0), size($1))
            return a == b ? $0.id < $1.id : a > b
        }.prefix(rowsShown + 20))
    }

    var selectedPrinting: Printing? { (rising + falling).first { $0.id == selection }?.printing }

    func addPastPrices() async {
        guard let fill, !isFilling else { return }
        isFilling = true
        fillProblem = await fill()
        isFilling = false
    }
}
