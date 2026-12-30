import CatalogueKit
import CollectionKit
import Foundation
import Observation

/// Bringing in a card list from a file: what it would do, then doing it.
@MainActor @Observable
final class ImportModel: Identifiable {
    enum Stage: Equatable {
        case reading
        case failed(String)
        case ready(ImportPlan)
        case saving
        case done
    }

    /// What to do with the cards that are already in the app.
    enum Existing { case keep, replace }

    let file: URL
    private(set) var stage = Stage.reading
    private(set) var problem: String?
    /// Nil until it's chosen. There's no default, because replacing takes cards out.
    var existing: Existing?
    /// For prices the file gives without a currency.
    var currency: Currency

    private let catalogue: Catalogue
    private let collection: CollectionModel
    private var session: CollectionSession { collection.session }

    init(file: URL, catalogue: Catalogue, collection: CollectionModel) {
        self.file = file
        self.catalogue = catalogue
        self.collection = collection
        currency = collection.session.currency
    }

    /// Cards already in the app.
    var ownedCopies: Int { session.owned.values.reduce(0, +) }

    /// Of the cards already in the app, how many are printings the file has too.
    var sharedCopies: Int {
        guard case .ready(let plan) = stage else { return 0 }
        return Set(plan.cards.map(\.printing.id)).reduce(0) { $0 + (session.owned[$1] ?? 0) }
    }

    var canImport: Bool {
        guard case .ready(let plan) = stage, !plan.cards.isEmpty else { return false }
        return ownedCopies == 0 || existing != nil
    }

    func read() async {
        guard stage == .reading else { return }
        do {
            stage = .ready(try await Self.plan(file, catalogue: catalogue, game: session.game))
        } catch {
            stage = .failed(error.localizedDescription)
        }
    }

    nonisolated private static func plan(
        _ file: URL, catalogue: Catalogue, game: Game
    ) async throws -> ImportPlan {
        try await ImportPlan(Data(contentsOf: file), catalogue: catalogue, game: game)
    }

    func save() async {
        guard canImport, case .ready(let plan) = stage else { return }
        stage = .saving
        problem = nil
        let copies = plan.copies(
            source: session.source, game: session.game, currency: currency, date: .now)
        do {
            try await collection.add(copies, replacing: existing == .replace)
            stage = .done
        } catch {
            problem = "Nothing was imported: \(error.localizedDescription)"
            stage = .ready(plan)
        }
    }
}
