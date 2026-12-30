import CatalogueKit
import CollectionKit
import Foundation
import Observation

/// The screens of an open collection, and which one is showing.
@MainActor @Observable
final class Workspace {
    enum Screen: String, CaseIterable, Identifiable {
        case add = "Add Cards"
        case collection = "Collection"
        var id: Self { self }
    }

    var screen = Screen.add {
        didSet { if screen != oldValue { collection.commitNotes() } }
    }
    let session: CollectionSession
    let addCards: AddCardsModel
    let collection: CollectionModel

    init(
        catalogue: Catalogue, store: CollectionStore, sets: [CardSet],
        settings: UserDefaults = .standard
    ) throws {
        session = try CollectionSession(store: store)
        addCards = AddCardsModel(
            catalogue: catalogue, session: session, sets: sets, settings: settings)
        collection = CollectionModel(catalogue: catalogue, session: session)
    }

    func undo() {
        if screen == .add { addCards.undoLast() } else { collection.undo() }
        addCards.refreshRecent()
    }

    func prepareToQuit() {
        collection.commitNotes()
        session.backUpNow()
    }
}
