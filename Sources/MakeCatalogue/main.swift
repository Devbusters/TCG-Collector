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
