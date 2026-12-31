import CatalogueKit
import CollectionKit
import Foundation
import Observation

/// One card added in this session, so it can be corrected or undone.
struct Addition: Identifiable, Equatable {
    let id = UUID()
    var printing: Printing
    var entryID: Int64
    var details: CopyDetails
}

@MainActor @Observable
final class AddCardsModel {
    struct Message: Equatable {
        var text: String
        var isProblem = false
    }

    private struct Query: Equatable {
        var text: String
        var setCode: String?
    }

    private(set) var catalogue: Catalogue
    private(set) var sets: [CardSet]
    let session: CollectionSession
    var game: Game { session.game }

    // MARK: Search

    var text = "" { didSet { if text != oldValue { search() } } }
    private(set) var results: [Printing] = []
    private(set) var selection: Int?
    /// Parts of the search that weren't understood.
    private(set) var problems: [String] = []
    /// How many cards the filters found, which can be more than `results` lists.
    private(set) var total: Int?
    /// Goes up whenever `results` is replaced, so the list can return to the top.
    private(set) var resultsVersion = 0
    /// Copies owned of each printing, by its ID.
    var owned: [String: Int] { session.owned }
    /// How many images fit side by side, so up and down move by a row.
    var columns = 1

    // MARK: Defaults for new cards

    var defaults: CopyDetails { didSet { saveDefaults() } }
    var lockedSet: CardSet? {
        didSet {
            settings.set(lockedSet?.code, forKey: "lockedSet")
            search()
        }
    }

    // MARK: Results of adding

    private(set) var recent: [Addition] = []
    private(set) var message: Message?
    /// The added card whose price is being typed, if any.
    var pricing: UUID?

    private let settings: UserDefaults
    /// The query that `results` and `selection` belong to.
    private var shown: Query?
    /// What to list when nothing is typed, kept so it's back at once after each card.
    private var untyped: (query: Query, results: SearchResults)?
    private var searching: Task<Void, Never>?
    private var submitting: Task<Void, Never>?
    /// How many submitted cards are still being looked up.
    private var unfinished = 0

    init(
        catalogue: Catalogue, session: CollectionSession, sets: [CardSet],
        settings: UserDefaults = .standard
    ) {
        self.catalogue = catalogue
        self.session = session
        let game = session.game
        self.sets = sets
        self.settings = settings
        func saved(_ key: String, _ options: [Game.Option], _ fallback: String) -> String {
            let value = settings.string(forKey: key)
            return options.contains { $0.id == value } ? value! : fallback
        }
        defaults = CopyDetails(
            finish: saved("finish", game.finishes, "nonfoil"),
            condition: saved("condition", game.conditions, "NM"),
            language: saved("language", game.languages, "en"),
            place: settings.string(forKey: "place") ?? "")
        lockedSet = sets.first { $0.code == settings.string(forKey: "lockedSet") }
        search()
    }

    /// Switches to a newer catalogue. Cards already found stay as they are, so a selection made
    /// just before Return can't move to another card.
    func use(_ new: Catalogue, sets: [CardSet]) {
        catalogue = new
        self.sets = sets
        untyped = nil
        if let set = sets.first(where: { $0.code == lockedSet?.code }), set != lockedSet {
            lockedSet = set
        } else if query.text.isEmpty, selection == nil {
            search()
        }
    }

    private func saveDefaults() {
        settings.set(defaults.finish, forKey: "finish")
        settings.set(defaults.condition, forKey: "condition")
        settings.set(defaults.language, forKey: "language")
        settings.set(defaults.place, forKey: "place")
    }

    // MARK: - Searching

    private var query: Query {
        Query(text: text.trimmingCharacters(in: .whitespaces), setCode: lockedSet?.code)
    }

    private func search() {
        searching?.cancel()
        let query = query
        if let untyped, untyped.query == query {
            show(untyped.results, for: query)
            return
        }
        searching = Task {
            do {
                let found = try await find(query)
                guard !Task.isCancelled, query == self.query else { return }
                if query.text.isEmpty { untyped = (query, found) }
                show(found, for: query)
            } catch {
                guard !Task.isCancelled else { return }
                message = Message(text: error.localizedDescription, isProblem: true)
            }
        }
    }

    private func find(_ query: Query) async throws -> SearchResults {
        try await catalogue.find(query.text, inSet: query.setCode, owned: Array(session.owned.keys))
    }

    private func show(_ found: SearchResults, for query: Query) {
        results = found.printings
        problems = found.problems
        total = found.total
        // Nothing typed, or a number that doesn't exist, selects nothing. Return then adds nothing.
        selection = found.firstIsMatch ? 0 : nil
        shown = query
        resultsVersion += 1
    }

    /// Whether the results belong to what is typed now, rather than to an earlier search.
    var showsCurrentResults: Bool { shown == query }
    var foundNothing: Bool { showsCurrentResults && results.isEmpty }

    func moveSelection(by step: Int) {
        guard !results.isEmpty else { return }
        guard let selection else {
            self.selection = 0
            return
        }
        let target = selection + step
        if results.indices.contains(target) { self.selection = target }
    }

    var selectedPrinting: Printing? {
        guard let selection, results.indices.contains(selection) else { return nil }
        return results[selection]
    }

    func select(_ printing: Printing) {
        selection = results.firstIndex { $0.id == printing.id }
    }

    // MARK: - Set lock

    /// Locks the set whose code is typed, or the selected card's set. Unlocks if neither applies.
    func toggleSetLock() {
        if let typed = sets.first(where: { $0.code.lowercased() == query.text.lowercased() }) {
            text = ""
            lockedSet = typed
        } else if lockedSet != nil {
            lockedSet = nil
        } else if let selection, results.indices.contains(selection) {
            let code = results[selection].setCode
            lockedSet = sets.first { $0.code == code }
        } else {
            message = Message(text: "Type a set code or select a card first, then lock its set.", isProblem: true)
        }
    }

    // MARK: - Adding

    /// Adds the selected printing and clears the field for the next card.
    func submit() {
        let query = query
        // With nothing typed, there must be a card picked with the arrow keys or the mouse.
        if query.text.isEmpty, shown != query || selection == nil { return }
        var chosen: Printing?
        if shown == query {
            guard let selection else {
                message = problem(query, results.isEmpty ? "" : " Use the arrow keys to pick a similar one.")
                return
            }
            chosen = results[selection]
        }
        if let chosen, unfinished == 0 {
            add(chosen, defaults)
            text = ""
            return
        }

        // Return came before the results did. Finish this card on its own while the next is typed,
        // rather than adding whatever an earlier search is still showing. Later cards wait their
        // turn, so they're added in the order they were typed.
        let defaults = defaults
        let previous = submitting
        text = ""
        unfinished += 1
        submitting = Task {
            await previous?.value
            defer { unfinished -= 1 }
            if let chosen {
                add(chosen, defaults)
                return
            }
            do {
                let found = try await find(query)
                if found.firstIsMatch, let printing = found.printings.first {
                    add(printing, defaults)
                } else {
                    message = problem(query, " Nothing was added.")
                    if text.isEmpty { text = query.text }
                }
            } catch {
                message = Message(text: error.localizedDescription, isProblem: true)
            }
        }
    }

    /// Waits for submitted cards to be added.
    func finishSubmitting() async { await submitting?.value }

    private func problem(_ query: Query, _ advice: String) -> Message {
        let place = lockedSet.map { " in \($0.name)" } ?? ""
        return Message(text: "No match for “\(query.text)”\(place).\(advice)", isProblem: true)
    }

    func add(_ printing: Printing) {
        add(printing, defaults)
        text = ""
    }

    private func add(_ printing: Printing, _ wanted: CopyDetails) {
        let (details, notes) = fit(wanted, to: printing)
        let card = CardReference(
            game: game.id, source: session.source, sourceID: printing.id, name: printing.name,
            setCode: printing.setCode, setName: printing.setName,
            collectorNumber: printing.collectorNumber)
        save { collection in
            let entry = try collection.add(card, details)
            recent.insert(Addition(printing: printing, entryID: entry.id, details: details), at: 0)
            let owned = entry.quantity > 1 ? " You now have \(entry.quantity) like this." : ""
            message = Message(text: (["Added \(printing.name), \(label(printing)).\(owned)"] + notes)
                .joined(separator: " "))
        }
    }

    /// Replaces defaults this printing doesn't come in, and says so.
    private func fit(_ wanted: CopyDetails, to printing: Printing) -> (CopyDetails, [String]) {
        var details = wanted
        var notes: [String] = []
        if !printing.finishes.contains(wanted.finish), let finish = printing.finishes.first {
            details.finish = finish
            notes.append("Saved as \(game.name(ofFinish: finish).lowercased()), because it has no \(game.name(ofFinish: wanted.finish).lowercased()) version.")
        }
        // The catalogue lists another language only for printings that have no English version.
        if wanted.language == "en", printing.language != "en" {
            details.language = printing.language
            notes.append("Saved as \(game.name(ofLanguage: printing.language)), because it has no English version.")
        }
        return (details, notes)
    }

    func label(_ printing: Printing) -> String {
        "\(printing.setCode.uppercased()) \(printing.collectorNumber)"
    }

    // MARK: - Correcting

    func undo(_ addition: Addition) {
        save { collection in
            try collection.remove(from: addition.entryID)
            recent.removeAll { $0.id == addition.id }
            message = Message(text: "Removed \(addition.printing.name), \(label(addition.printing)).")
        }
    }

    func undoLast() {
        if let last = recent.first { undo(last) }
    }

    func repeatLast() {
        if let last = recent.first { add(last.printing, last.details) }
    }

    func change(_ addition: Addition, to details: CopyDetails) {
        guard details != addition.details,
              addition.printing.finishes.contains(details.finish),
              let index = recent.firstIndex(where: { $0.id == addition.id }) else { return }
        save { collection in
            let entry = try collection.change(of: addition.entryID, to: details)
            recent[index].entryID = entry.id
            recent[index].details = details
            message = Message(text: "Changed \(addition.printing.name) to \(describe(details)).")
        }
    }

    func changeLast(_ edit: (inout CopyDetails) -> Void) {
        guard let last = recent.first else { return }
        var details = last.details
        edit(&details)
        change(last, to: details)
    }

    /// Saves what was paid, in the currency prices are shown in. Empty text removes it.
    /// - Returns: false if the text isn't an amount.
    func setPaid(_ text: String, for addition: Addition) -> Bool {
        let isEmpty = text.trimmingCharacters(in: .whitespaces).isEmpty
        let cents = Currency.cents(from: text)
        guard isEmpty || cents != nil else { return false }
        var details = addition.details
        details.paid = cents.map { Paid(cents: $0, currency: session.currency.rawValue) }
        change(addition, to: details)
        return true
    }

    func paid(_ details: CopyDetails) -> String? {
        details.paid.flatMap { paid in
            Currency(rawValue: paid.currency).map { "paid \($0.format(paid.cents) as String)" }
        }
    }

    func describe(_ details: CopyDetails) -> String {
        ([game.name(ofCondition: details.condition), game.name(ofLanguage: details.language),
          game.name(ofFinish: details.finish)] + [paid(details), details.place.isEmpty ? nil : details.place].compactMap { $0 })
            .joined(separator: ", ")
    }

    func finish(after current: String, in available: [String]) -> String {
        next(after: current, in: game.finishes.map(\.id).filter(available.contains))
    }

    func language(after current: String) -> String {
        next(after: current, in: game.languages.map(\.id))
    }

    private func next(after current: String, in options: [String]) -> String {
        guard let index = options.firstIndex(of: current) else { return options.first ?? current }
        return options[(index + 1) % options.count]
    }

    /// Catches up with changes made on the collection screen.
    func refreshRecent() {
        guard !recent.isEmpty, let entries = try? session.entries() else { return }
        let byID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
        recent = recent.compactMap { addition in
            guard let entry = byID[addition.entryID],
                  entry.card.sourceID == addition.printing.id else { return nil }
            var addition = addition
            addition.details = entry.details
            return addition
        }
    }

    private func save(_ change: (CollectionStore) throws -> Void) {
        do {
            try session.save(change)
        } catch {
            message = Message(text: "Not saved: \(error.localizedDescription)", isProblem: true)
        }
    }
}
