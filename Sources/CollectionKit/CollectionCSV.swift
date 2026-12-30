import Foundation

/// The collection as a spreadsheet file, with one row for each entry.
public enum CollectionCSV {
    static let header = [
        "Quantity", "Name", "Set Code", "Set Name", "Collector Number", "Finish", "Condition",
        "Language", "Date Added", "Notes", "Game", "Source", "Source ID",
    ]

    public static func text(_ entries: [CollectionEntry], game: Game) -> String {
        let rows = entries.map { entry in
            [
                String(entry.quantity), entry.card.name, entry.card.setCode, entry.card.setName,
                entry.card.collectorNumber, game.name(ofFinish: entry.details.finish),
                game.name(ofCondition: entry.details.condition),
                game.name(ofLanguage: entry.details.language),
                entry.addedAt.formatted(.iso8601), entry.notes,
                entry.card.game, entry.card.source, entry.card.sourceID,
            ]
        }
        return ([header] + rows)
            .map { $0.map(quoted).joined(separator: ",") + "\r\n" }.joined()
    }

    private static func quoted(_ value: String) -> String {
        // Checked by scalar, because Swift treats "\r\n" as one character.
        guard value.unicodeScalars.contains(where: { ",\"\r\n".unicodeScalars.contains($0) })
        else { return value }
        return "\"" + value.replacing("\"", with: "\"\"") + "\""
    }
}
