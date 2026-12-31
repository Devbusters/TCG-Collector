import Foundation

public struct ScryfallClient: Sendable {
    struct BulkFile: Decodable, Sendable {
        var updatedAt: Date
        var url: URL

        enum CodingKeys: String, CodingKey {
            case updatedAt = "updated_at", url = "jsonl_download_uri"
        }
    }

    private let userAgent: String

    /// Scryfall requires a User-Agent that names the app and its version.
    public init(appVersion: String) {
        userAgent = "TCGCollector/\(appVersion)"
    }

    enum Bulk: String {
        /// Every printing, mostly in English.
        case cards = "default_cards"
        case rulings
    }

    /// Where to find today's file.
    func bulkFile(_ bulk: Bulk) async throws -> BulkFile {
        let url = URL(string: "https://api.scryfall.com/bulk-data/\(bulk.rawValue)")!
        let (data, response) = try await URLSession.shared.data(for: request(url))
        try check(response)
        guard let file = try? Self.decodeBulkFile(data) else {
            throw CatalogueError.unexpectedFormat
        }
        return file
    }

    static func decodeBulkFile(_ data: Data) throws -> BulkFile {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            return try Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))
        }
        return try decoder.decode(BulkFile.self, from: data)
    }

    /// The address of each set's symbol, by the set's code.
    func setIcons() async throws -> [String: String] {
        let (data, response) = try await URLSession.shared.data(
            for: request(URL(string: "https://api.scryfall.com/sets")!))
        try check(response)
        return try Self.decodeSetIcons(data)
    }

    static func decodeSetIcons(_ data: Data) throws -> [String: String] {
        struct Sets: Decodable {
            struct Item: Decodable { var code: String; var icon_svg_uri: String }
            var data: [Item]
        }
        guard let sets = try? JSONDecoder().decode(Sets.self, from: data) else {
            throw CatalogueError.unexpectedFormat
        }
        // What comes after the question mark changes every week, though the symbol doesn't.
        return Dictionary(sets.data.map { ($0.code, String($0.icon_svg_uri.prefix { $0 != "?" })) }) { first, _ in first }
    }

    /// Returns a temporary file, which the caller deletes.
    func download(
        _ file: BulkFile, progress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws -> URL {
        try await download(file.url, progress: progress)
    }

    func download(_ address: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let observer = DownloadObserver(progress: progress)
        let (url, response) = try await URLSession.shared.download(
            for: request(address), delegate: observer)
        do {
            try check(response)
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
        return url
    }

    /// Fetches a card image.
    public func data(from url: URL) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: request(url))
        try check(response)
        return data
    }

    private func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("*/*", forHTTPHeaderField: "Accept")
        return request
    }

    private func check(_ response: URLResponse) throws {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw CatalogueError.server(status: status) }
    }
}

/// Async downloads don't report progress themselves, so this watches the task.
private final class DownloadObserver: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let progress: @Sendable (Double) -> Void
    private var observation: NSKeyValueObservation?

    init(progress: @escaping @Sendable (Double) -> Void) {
        self.progress = progress
    }

    // Called once, before the task starts.
    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        observation = task.progress.observe(\.fractionCompleted) { [progress] value, _ in
            progress(value.fractionCompleted)
        }
    }
}
