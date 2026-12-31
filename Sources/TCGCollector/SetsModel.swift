import CatalogueKit
import Foundation
import Observation

/// How complete each set is, and the cards of the set being looked at.
@MainActor @Observable
final class SetsModel {
    enum Sort: String, CaseIterable, Identifiable {
        case newest = "Newest", name = "Name", complete = "Most Complete"
        var id: Self { self }
    }

    enum Show: String, CaseIterable, Identifiable {
        case all = "All", missing = "Missing", owned = "Owned"
        var id: Self { self }
    }

    struct Count: Equatable {
        var owned: Int
        var total: Int

        var isComplete: Bool { owned == total }
        var fraction: Double { total == 0 ? 0 : Double(owned) / Double(total) }
        /// Rounded down, so only a complete set says 100%.
        var percentage: String {
            let percent = total == 0 ? 0 : owned * 100 / total
            return percent == 0 && owned > 0 ? "Under 1%" : "\(percent)%"
        }
    }

    /// What the numbers on screen were worked out from.
    struct Source: Equatable {
        var revision: Int
        var catalogueDate: Date
        var openSet: String?
    }

    let session: CollectionSession

    // MARK: Choices

    var searchText = ""
    var sort = Sort.newest
    /// Leaves out sets with no cards in the collection.
    var hidesEmptySets: Bool {
        didSet { settings.set(hidesEmptySets, forKey: "hidesEmptySets") }
    }
    /// Counts each different card once, rather than every printing of it.
    var countsUniqueCards: Bool {
        didSet { settings.set(countsUniqueCards, forKey: "countsUniqueCards") }
    }
    var show = Show.all

    // MARK: What's shown

    private(set) var progress: [SetProgress] = []
    private(set) var hasLoaded = false
    private(set) var problem: String?
    private(set) var openSet: CardSet?
    /// The ID of the printing picked in the open set.
    var selection: String?

    private var catalogue: Catalogue
    private let settings: UserDefaults
    /// Every printing in the open set, in number order.
    private var printings: [Printing] = []

    init(catalogue: Catalogue, session: CollectionSession, settings: UserDefaults) {
        self.catalogue = catalogue
        self.session = session
        self.settings = settings
        countsUniqueCards = settings.bool(forKey: "countsUniqueCards")
        hidesEmptySets = settings.bool(forKey: "hidesEmptySets")
    }

    func use(_ new: Catalogue) { catalogue = new }

    var source: Source {
        Source(revision: session.revision, catalogueDate: catalogue.info.sourceDate,
               openSet: openSet?.code)
    }

    /// Works the numbers out again. Run it whenever `source` changes.
    func refresh() async {
        let source = source
        do {
            let progress = try await catalogue.setProgress(owned: Array(session.owned.keys))
            let printings = if let code = source.openSet {
                try await catalogue.search("", inSet: code).printings
            } else {
                [Printing]()
            }
            guard source == self.source else { return }
            self.progress = progress
            self.printings = printings
            problem = nil
        } catch {
            guard !Task.isCancelled else { return }
            problem = error.localizedDescription
        }
        hasLoaded = true
    }

    // MARK: - Sets

    func count(_ set: SetProgress) -> Count {
        countsUniqueCards
            ? Count(owned: set.ownedCards, total: set.cards)
            : Count(owned: set.ownedPrintings, total: set.printings)
    }

    var visibleSets: [SetProgress] {
        let text = searchText.trimmingCharacters(in: .whitespaces)
        let found = progress.filter {
            (!hidesEmptySets || $0.ownedPrintings > 0)
                && (text.isEmpty || $0.set.name.localizedStandardContains(text)
                    || $0.set.code.localizedCaseInsensitiveContains(text))
        }
        func byName(_ a: SetProgress, _ b: SetProgress) -> Bool {
            a.set.name.localizedStandardCompare(b.set.name) == .orderedAscending
        }
        switch sort {
        case .newest: return found // the catalogue's own order
        case .name: return found.sorted(by: byName)
        case .complete:
            return found.sorted {
                let (a, b) = (count($0).fraction, count($1).fraction)
                return a == b ? byName($0, $1) : a > b
            }
        }
    }

    // MARK: - One set

    func open(_ set: CardSet) {
        printings = []
        selection = nil
        show = .all
        openSet = set
    }

    func close() {
        openSet = nil
        selection = nil
    }

    var openCount: Count? {
        progress.first { $0.set.code == openSet?.code }.map(count)
    }

    var isLoadingSet: Bool { openSet != nil && printings.isEmpty && problem == nil }

    func owned(_ printing: Printing) -> Int { session.owned[printing.id] ?? 0 }

    var cards: [Printing] {
        switch show {
        case .all: counted
        case .missing: missing
        case .owned: counted.filter { owned($0) > 0 }
        }
    }

    var missing: [Printing] { counted.filter { owned($0) == 0 } }

    /// The printings that count towards the open set.
    private var counted: [Printing] {
        guard countsUniqueCards else { return printings }
        // One printing stands for each card: one that's owned, or else the lowest number.
        var chosen: [String: Printing] = [:]
        for printing in printings {
            if let current = chosen[printing.cardID], owned(current) > 0 || owned(printing) == 0 {
                continue
            }
            chosen[printing.cardID] = printing
        }
        return printings.filter { chosen[$0.cardID]?.id == $0.id }
    }

    /// The list of missing cards that's open, if any.
    var shoppingList: ShoppingListModel?

    func openShoppingList() {
        guard let openSet, !missing.isEmpty else { return }
        shoppingList = ShoppingListModel(
            subject: openSet.name, wanted: missing.map { .init(printingID: $0.id) },
            catalogue: catalogue, session: session, settings: settings)
    }

    var selectedPrinting: Printing? { cards.first { $0.id == selection } }
}
