import CatalogueKit
import CollectionKit
import Foundation
import Observation

/// The screens of an open collection, and which one is showing.
@MainActor @Observable
final class Workspace {
    enum Screen: String, CaseIterable, Identifiable {
        case add = "All Cards"
        case collection = "Collection"
        case decks = "Decks"
        case finance = "Finance"
        var id: Self { self }
    }

    var screen = Screen.add {
        didSet { if screen != oldValue { collection.commitDrafts() } }
    }
    let session: CollectionSession
    let addCards: AddCardsModel
    let collection: CollectionModel
    let sets: SetsModel
    let decks: DecksModel
    let finance: FinanceModel
    /// The card whose details are open, if any.
    var detail: CardDetailModel?
    /// The file being imported, if any.
    var importing: ImportModel?
    private(set) var catalogue: Catalogue
    /// Nil until prices are being recorded.
    var history: PriceHistory? { didSet { finance.history = history } }
    /// Gets past prices, and returns what went wrong, if anything. Nil if this app can't.
    var fillHistory: (() async -> String?)? { didSet { finance.fill = fillHistory } }

    init(
        catalogue: Catalogue, store: CollectionStore, sets: [CardSet],
        settings: UserDefaults = .standard
    ) throws {
        self.catalogue = catalogue
        session = try CollectionSession(store: store, settings: settings)
        addCards = AddCardsModel(
            catalogue: catalogue, session: session, sets: sets, settings: settings)
        collection = CollectionModel(catalogue: catalogue, session: session)
        self.sets = SetsModel(catalogue: catalogue, session: session, settings: settings)
        decks = DecksModel(catalogue: catalogue, session: session, settings: settings)
        finance = FinanceModel(catalogue: catalogue, session: session, settings: settings)
        collection.onRename = { [addCards] old, new in
            if addCards.defaults.place == old { addCards.defaults.place = new }
        }
    }

    /// Moves every screen to a newer catalogue, without losing what's typed or selected.
    func use(_ new: Catalogue) async throws {
        let newSets = try await new.sets()
        try await collection.use(new)
        addCards.use(new, sets: newSets)
        sets.use(new)
        decks.use(new)
        finance.use(new)
        catalogue = new
    }

    func showDetails(of printing: Printing) {
        collection.commitDrafts()
        detail = CardDetailModel(
            printing: printing, catalogue: catalogue, history: history, session: session,
            fillHistory: fillHistory)
    }

    /// Opens the details of the selected card on either screen.
    func showSelectedDetails() {
        let printing = switch screen {
        case .add: addCards.selectedPrinting
        case .collection where collection.layout == .sets: sets.selectedPrinting
        case .collection: collection.selected.first?.card?.printing
        case .decks: decks.selectedPrinting
        case .finance: finance.selectedPrinting
        }
        if let printing { showDetails(of: printing) }
    }

    /// Shows what importing a file would do.
    func startImport(of file: URL) {
        screen = .collection // where the cards will be, and where the import can be undone
        collection.commitDrafts()
        importing = ImportModel(file: file, catalogue: catalogue, collection: collection)
    }

    func undo() {
        switch screen {
        case .add: addCards.undoLast()
        case .collection where collection.layout == .sets: return // nothing changes there
        case .collection: collection.undo()
        case .decks: decks.undo()
        case .finance: return // nothing changes there
        }
        addCards.refreshRecent()
    }

    func prepareToQuit() {
        collection.commitDrafts()
        session.backUpNow()
    }
}
