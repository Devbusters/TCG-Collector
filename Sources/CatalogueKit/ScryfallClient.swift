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

    /// Where to find today's file of every printing, mostly in English.
    func bulkFile() async throws -> BulkFile {
        let url = URL(string: "https://api.scryfall.com/bulk-data/default_cards")!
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

    /// Returns a temporary file, which the caller deletes.
    func download(
        _ file: BulkFile, progress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        let observer = DownloadObserver(progress: progress)
        let (url, response) = try await URLSession.shared.download(
            for: request(file.url), delegate: observer)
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
