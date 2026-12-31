import CatalogueKit
import CollectionKit
import Foundation

/// What importing a file would do. Making one changes nothing.
struct ImportPlan: Sendable, Equatable {
    struct Card: Sendable, Equatable {
        var printing: Printing
        var finish: String
        var language: String
        var line: ImportFile.Line
    }

    struct Note: Sendable, Equatable, Identifiable {
        var text: String
        var lines: Int
        var id: String { text }
    }

    var origin: String?
    var cards: [Card] = []
    /// The lines that can't be imported, in the file's order.
    var problems: [ImportFile.Problem] = []
    var notes: [Note] = []

    /// How many copies there are, which can be more than the lines.
    var copies: Int { cards.reduce(0) { $0 + $1.line.quantity } }
    var lineCount: Int { cards.count + problems.count }
    /// Lines with a price paid in a currency the file doesn't name.
    var pricesWithoutCurrency: Int {
        cards.count { $0.line.paidCents != nil && $0.line.paidCurrency == nil }
    }

    init(_ data: Data, catalogue: Catalogue, game: Game) async throws {
        let file = try ImportFile(data, game: game)
        origin = file.origin
        problems = file.problems
        var counts = file.notes
        let matches = try await catalogue.match(file.lines.map {
            PrintingQuery(id: $0.sourceID, name: $0.name, sets: $0.sets,
                          collectorNumber: $0.collectorNumber, language: $0.language)
        })
        for (line, match) in zip(file.lines, matches) {
            guard case .found(let printing) = match else {
                problems.append(.init(line: line.number, name: line.name,
                                      reason: Self.reason(match, for: line)))
                continue
            }
            var finish = line.finish ?? printing.finishes.first { $0 == "nonfoil" }
                ?? printing.finishes.first ?? "nonfoil"
            if !printing.finishes.contains(finish) {
                // Some apps don't say which finish a card has when it only comes in one.
                guard printing.finishes.count == 1 else {
                    let name = game.name(ofFinish: finish).lowercased()
                    problems.append(.init(line: line.number, name: line.name,
                                          reason: "This printing has no \(name) version."))
                    continue
                }
                finish = printing.finishes[0]
                counts["The finish is corrected, because the card only comes in one", default: 0] += 1
            }
            let known = game.languages.contains { $0.id == printing.language }
            cards.append(Card(
                printing: printing, finish: finish,
                language: line.language ?? (known ? printing.language : "en"), line: line))
        }
        problems.sort { $0.line < $1.line }
        let withoutCondition = cards.count { $0.line.condition == nil }
        if withoutCondition > 0, !counts.keys.contains(where: { $0.hasSuffix("becomes Near Mint") }) {
            counts["No condition is given, so Near Mint is used"] = withoutCondition
        }
        let placed = cards.count { !$0.line.place.isEmpty }
        if placed > 0 { counts["The binder or box is kept as the card's place"] = placed }
        notes = counts.map { Note(text: $0.key, lines: $0.value) }
            .sorted { ($1.lines, $0.text) < ($0.lines, $1.text) }
    }

    private static func reason(_ match: PrintingMatch, for line: ImportFile.Line) -> String {
        let set = line.sets.last ?? ""
        return switch match {
        case .found: ""
        case .otherCard(let printing):
            "\(set) \(line.collectorNumber) is \(printing.name)."
        case .several(let count):
            "\(set) has \(count) versions of it, and the file doesn't say which."
        case .unknownSet: "The catalogue has no set called “\(set)”."
        case .notInSet: "It isn't in \(set)."
        case .notEnoughDetails: "The file doesn't say which set it's from."
        }
    }

    /// - Parameters:
    ///   - currency: for prices the file gives without one.
    ///   - date: for cards the file gives no date for.
    func copies(source: String, game: Game, currency: Currency, date: Date) -> [NewCopies] {
        cards.map { card in
            let printing = card.printing
            return NewCopies(
                card: CardReference(
                    game: game.id, source: source, sourceID: printing.id, name: printing.name,
                    setCode: printing.setCode, setName: printing.setName,
                    collectorNumber: printing.collectorNumber),
                details: CopyDetails(
                    finish: card.finish, condition: card.line.condition ?? "NM",
                    language: card.language,
                    paid: card.line.paidCents.map {
                        Paid(cents: $0, currency: card.line.paidCurrency ?? currency.rawValue)
                    },
                    place: card.line.place),
                quantity: card.line.quantity, addedAt: card.line.addedAt ?? date,
                notes: card.line.notes)
        }
    }
}
