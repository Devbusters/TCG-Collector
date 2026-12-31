import AppKit
import CollectionKit
import Foundation
import Observation

/// The open collection, shared by every screen. All changes go through `save`, so counts stay
/// right everywhere and backups are made.
@MainActor @Observable
final class CollectionSession {
    let game = Game.magic
    let source = "scryfall"

    /// Copies owned of each printing, by its ID.
    private(set) var owned: [String: Int] = [:]
    /// Goes up with every change, so screens know to refresh.
    private(set) var revision = 0
    private(set) var backupProblem: String?
    /// Binders and boxes with cards in them, by name.
    private(set) var places: [String] = []
    /// What prices are shown in.
    var currency: Currency { didSet { settings.set(currency.rawValue, forKey: "currency") } }

    /// Which part of a card's details was last looked at.
    var detailTab: DetailTab {
        didSet { settings.set(detailTab.rawValue, forKey: "detailTab") }
    }

    /// How wide cards are in every grid, at least.
    var cardWidth: Double {
        didSet { settings.set(String(cardWidth), forKey: "cardWidth") }
    }

    func zoom(by points: Double) {
        cardWidth = min(max(cardWidth + points, CardSize.range.lowerBound), CardSize.range.upperBound)
    }

    private let store: CollectionStore
    private let settings: UserDefaults
    private var backup: Task<Void, Never>?

    init(store: CollectionStore, settings: UserDefaults = .standard) throws {
        self.store = store
        self.settings = settings
        currency = settings.string(forKey: "currency").flatMap(Currency.init) ?? .euro
        detailTab = settings.string(forKey: "detailTab").flatMap(DetailTab.init) ?? .card
        let width = settings.string(forKey: "cardWidth").flatMap(Double.init) ?? CardSize.usual
        cardWidth = CardSize.range.contains(width) ? width : CardSize.usual
        owned = try store.quantities(game: game.id, source: source)
        places = try store.places()
    }

    var latestBackup: Date? { store.latestBackup }

    func showBackups() {
        let folder = store.backupFolder
        let exists = FileManager.default.fileExists(atPath: folder.path)
        NSWorkspace.shared.open(exists ? folder : folder.deletingLastPathComponent())
    }

    func csv() throws -> String { CollectionCSV.text(try store.entries(), game: game) }

    func entries() throws -> [CollectionEntry] { try store.entries() }

    func entries(ofPrinting id: String) throws -> [CollectionEntry] {
        try store.entries(game: game.id, source: source, sourceID: id)
    }

    func save<Result>(_ change: (CollectionStore) throws -> Result) throws -> Result {
        let result = try change(store)
        revision += 1
        scheduleBackup()
        owned = try store.quantities(game: game.id, source: source)
        places = try store.places()
        return result
    }

    // MARK: - Decks

    func decks() throws -> [Deck] { try store.decks(game: game.id, source: source) }

    func save(_ deck: Deck) throws -> Deck {
        defer { scheduleBackup() }
        return try store.save(deck, game: game.id, source: source)
    }

    func deleteDeck(_ id: Int64) throws {
        try store.deleteDeck(id)
        scheduleBackup()
    }

    // MARK: - Backups

    /// Adds many cards without holding up the window, after making a backup of its own.
    func add(_ copies: [NewCopies], replacing: Bool) async throws -> CollectionEdit {
        let store = store
        let edit = try await Task.detached {
            try store.backUpBeforeImport()
            return try store.add(copies, replacing: replacing)
        }.value
        try save { _ in }
        return edit
    }

    /// Backs up a few minutes after a change, so a long session makes one copy now and then.
    private func scheduleBackup() {
        guard backup == nil else { return }
        backup = Task {
            try? await Task.sleep(for: .seconds(300))
            backup = nil
            backUpNow()
        }
    }

    func backUpNow() {
        do {
            try store.backUpIfNeeded()
            backupProblem = nil
        } catch {
            backupProblem = "Couldn't back up the collection: \(error.localizedDescription)"
        }
    }
}
