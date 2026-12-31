import CatalogueKit
import Foundation

// Usage: MakeCatalogue <folder>
// Puts today's catalogue.sqlite in the folder. One made less than a day ago is used again, as
// Scryfall asks apps not to download the same data repeatedly.

guard CommandLine.arguments.count == 2 else {
    print("Usage: MakeCatalogue <folder>")
    exit(2)
}
let store = CatalogueStore(folder: URL(filePath: CommandLine.arguments[1]))
var catalogue = store.open()
if (catalogue?.info.sourceDate.timeIntervalSinceNow ?? -.infinity) < -24 * 3600 {
    let current = catalogue?.info.sourceDate
    catalogue = try await store.update(
        using: ScryfallClient(appVersion: "build"), ifNewerThan: current) { _ in } ?? catalogue
}
guard let catalogue else { fatalError("Scryfall had no catalogue") }
print("Catalogue of \(catalogue.info.printingCount) printings from \(catalogue.info.sourceDate.formatted(.iso8601))")


// The table for past prices never changes, so one that's there is used again.
let table = URL(filePath: CommandLine.arguments[1]).appending(path: "price-ids.bin")
if (try? PriceIDs(table: table)) == nil {
    let (legacy, response) = try await URLSession.shared.data(from: PriceIDs.legacyTable)
    guard (response as? HTTPURLResponse)?.statusCode == 200 else { fatalError("Couldn't get the price IDs") }
    try PriceIDs.makeTable(from: legacy).write(to: table, options: .atomic)
}
print("Price IDs: \(try Data(contentsOf: table).count / 32)")
