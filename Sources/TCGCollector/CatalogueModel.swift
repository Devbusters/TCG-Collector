import CatalogueKit
import Foundation
import Observation

@MainActor @Observable
final class CatalogueModel {
    enum State {
        case missing
        case updating(CatalogueStore.Progress)
        case ready(Catalogue)
    }

    private(set) var state: State
    private(set) var errorMessage: String?

    private let store: CatalogueStore
    private let scryfall: ScryfallClient

    init() {
        store = CatalogueStore(folder: .applicationSupportDirectory.appending(path: "TCG Collector"))
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString")
        scryfall = ScryfallClient(appVersion: version as? String ?? "dev")
        state = store.open().map(State.ready) ?? .missing
    }

    func download() async {
        guard case .missing = state else { return }
        errorMessage = nil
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
            state = .ready(catalogue)
        case .failure(let error):
            state = .missing
            errorMessage = error.localizedDescription
        }
    }
}
