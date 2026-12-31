import CatalogueKit
import CollectionKit
import Foundation
import Observation

/// Gets the catalogue and collection ready, then hands over to the workspace.
@MainActor @Observable
final class AppModel {
    enum State {
        case opening
        case missingCatalogue
        case updating(CatalogueStore.Progress)
        case ready(Workspace)
        case failed(String)
    }

    /// How getting a newer catalogue is going, while the current one stays in use.
    enum Update: Equatable {
        case idle
        case running(CatalogueStore.Progress)
        case finished(String)
        case failed(String)

        var isRunning: Bool { if case .running = self { true } else { false } }
    }

    private(set) var state = State.opening
    private(set) var update = Update.idle
    /// Whether to suggest an update, because the catalogue is over a week old.
    private(set) var offersUpdate = false
    var updatesDaily: Bool {
        didSet {
            settings.set(updatesDaily, forKey: "updatesDaily")
            if updatesDaily { Task { await updateIfDue() } }
        }
    }

    private(set) var historyProblem: String?
    /// Goes up when prices are recorded.
    private(set) var historyVersion = 0
    private(set) var downloadError: String?
    let images: ImageStore

    var workspace: Workspace? {
        if case .ready(let workspace) = state { workspace } else { nil }
    }

    private let folder: URL
    private let store: CatalogueStore
    private let scryfall: ScryfallClient
    private let settings: UserDefaults
    private var history: PriceHistory?
    private var recording: Task<Void, Never>?
    private var declinedOffer = false

    init(
        folder: URL = .applicationSupportDirectory.appending(path: "TCG Collector"),
        settings: UserDefaults = .standard
    ) {
        self.folder = folder
        self.settings = settings
        updatesDaily = settings.bool(forKey: "updatesDaily")
        store = CatalogueStore(
            folder: folder, included: Bundle.main.url(forResource: "catalogue", withExtension: "sqlite"))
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
        do {
            if let catalogue = try await fetch(onProgress: { state = .updating($0) }) {
                await use(catalogue)
            }
        } catch {
            state = .missingCatalogue
            downloadError = error.localizedDescription
        }
    }

    private func fetch(
        ifNewerThan current: Date? = nil, onProgress: (CatalogueStore.Progress) -> Void
    ) async throws -> Catalogue? {
        onProgress(.downloading(fraction: 0))
        let (updates, continuation) = AsyncStream.makeStream(
            of: CatalogueStore.Progress.self, bufferingPolicy: .bufferingNewest(1))
        let work = Task {
            defer { continuation.finish() }
            return try await store.update(using: scryfall, ifNewerThan: current) {
                continuation.yield($0)
            }
        }
        for await progress in updates { onProgress(progress) }
        return try await work.value
    }

    // MARK: - Updating

    /// Gets the latest cards and prices. The collection isn't touched.
    /// - Parameter quietly: says nothing if it fails, for updates nobody asked for.
    func updateCatalogue(quietly: Bool = false) async {
        guard let workspace, !update.isRunning else { return }
        update = .running(.downloading(fraction: 0))
        // Yesterday's prices are only in the catalogue that's about to be replaced.
        await recording?.value
        do {
            let current = workspace.catalogue.info.sourceDate
            let new = try await fetch(ifNewerThan: current) { update = .running($0) }
            if let new {
                try await workspace.use(new)
                record(new)
            }
            let date = (new?.info.sourceDate ?? current).formatted(date: .long, time: .shortened)
            update = .finished(new == nil
                ? "You already have the latest cards and prices, from \(date)."
                : "Cards and prices are now from \(date).")
        } catch {
            update = quietly ? .idle : .failed("Not updated: \(error.localizedDescription)")
        }
        checkAge()
    }

    func dismissUpdate() {
        if update == .idle { declinedOffer = true } else if !update.isRunning { update = .idle }
        checkAge()
    }

    /// Checks every hour for as long as the window is open.
    func keepUpToDate() async {
        while !Task.isCancelled {
            await updateIfDue()
            try? await Task.sleep(for: .seconds(3600))
        }
    }

    private func updateIfDue() async {
        if updatesDaily, age > 24 * 3600 { await updateCatalogue(quietly: true) }
        checkAge()
    }

    private var age: TimeInterval {
        workspace.map { Date.now.timeIntervalSince($0.catalogue.info.sourceDate) } ?? 0
    }

    private func checkAge() { offersUpdate = !declinedOffer && age > 7 * 24 * 3600 }

    // MARK: - Price history

    /// Adds the catalogue's prices to the history, in the background. A problem here never
    /// gets in the way of the collection.
    private func record(_ catalogue: Catalogue) {
        let previous = recording
        recording = Task {
            await previous?.value
            do {
                let history = try history ?? PriceHistory(folder: folder)
                self.history = history
                workspace?.history = history
                try await history.record(catalogue)
                historyProblem = nil
            } catch {
                historyProblem = "Today's prices weren't added: \(error.localizedDescription)"
            }
            historyVersion += 1
        }
    }

    func priceHistorySummary() async -> PriceHistory.Summary? {
        try? await history?.summary()
    }

    var priceHistorySize: Int? {
        _ = historyVersion // so the view updates when prices are recorded
        return history.flatMap {
            try? FileManager.default.attributesOfItem(atPath: $0.file.path)[.size] as? Int
        }
    }

    // MARK: - Opening

    private func use(_ catalogue: Catalogue) async {
        do {
            let workspace = try Workspace(
                catalogue: catalogue, store: try CollectionStore(folder: folder),
                sets: try await catalogue.sets())
            workspace.session.backUpNow()
            state = .ready(workspace)
            record(catalogue)
        } catch {
            state = .failed("""
                \(error.localizedDescription)

                Nothing was changed. Your collection and its backups are in \
                \(folder.path(percentEncoded: false)).
                """)
        }
    }
}
