import Foundation

/// Downloads past prices from mtgjson.com.
public struct MTGJSONClient: Sendable {
    private static let file = URL(string: "https://mtgjson.com/api/v5/AllPrices.json.xz")!
    private let client: ScryfallClient

    public init(appVersion: String) { client = ScryfallClient(appVersion: appVersion) }

    /// Returns a temporary file, which the caller deletes.
    func pastPrices(progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        do {
            return try await client.download(Self.file, progress: progress)
        } catch CatalogueError.server(let status) {
            throw CatalogueError.priceServer(status: status)
        }
    }
}
