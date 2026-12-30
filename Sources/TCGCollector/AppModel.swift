import CatalogueKit
import CollectionKit
import Foundation
import Observation

/// Gets the catalogue and collection ready, then hands over to the add screen.
@MainActor @Observable
final class AppModel {
    enum State {
        case opening
        case missingCatalogue
        case updating(CatalogueStore.Progress)
        case ready(AddCardsModel)
        case failed(String)
    }

    private(set) var state = State.opening
    private(set) var downloadError: String?
    let images: ImageStore

    var addCards: AddCardsModel? {
        if case .ready(let model) = state { model } else { nil }
    }

    private let folder: URL
    private let store: CatalogueStore
    private let scryfall: ScryfallClient

    init(folder: URL = .applicationSupportDirectory.appending(path: "TCG Collector")) {
        self.folder = folder
        store = CatalogueStore(folder: folder)
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString")
        scryfall = ScryfallClient(appVersion: version as? String ?? "dev")
        images = ImageStore(folder: folder.appending(path: "Images"), scryfall: scryfall)
    }

    func start() async {
        guard case .opening = state else { return }
        if let catalogue = store.open() {
            await use(catalogue)
        } else {
            state = .missingCatalogue
        }
    }

    func download() async {
        guard case .missingCatalogue = state else { return }
        downloadError = nil
        state = .updating(.downloading(fraction: 0))
        let (updates, continuation) = AsyncStream.makeStream(
            of: CatalogueStore.Progress.self, bufferingPolicy: .bufferingNewest(1))
        let watcher = Task {
            for await progress in updates { state = .updating(progress) }
        }
        let result: Result<Catalogue, Error>
        do {
            result = .success(try await store.update(using: scryfall) { continuation.yield($0) })
        } catch {
            result = .failure(error)
        }
        continuation.finish()
        await watcher.value
        switch result {
        case .success(let catalogue):
            await use(catalogue)
        case .failure(let error):
            state = .missingCatalogue
            downloadError = error.localizedDescription
        }
    }

    private func use(_ catalogue: Catalogue) async {
        do {
            let collection = try CollectionStore(folder: folder)
            let model = AddCardsModel(
                catalogue: catalogue, collection: collection, sets: try await catalogue.sets())
            model.backUpNow()
            state = .ready(model)
        } catch {
            state = .failed("""
                \(error.localizedDescription)

                Nothing was changed. Your collection and its backups are in \
                \(folder.path(percentEncoded: false)).
                """)
        }
    }
}
