import Foundation

/// Keeps the catalogue file on disk and replaces it with a fresh download.
public struct CatalogueStore: Sendable {
    public enum Progress: Sendable, Equatable {
        case downloading(fraction: Double)
        case importing(printings: Int)
    }

    private let folder: URL
    private var file: URL { folder.appending(path: "catalogue.sqlite") }

    public init(folder: URL) {
        self.folder = folder
    }

    public func open() -> Catalogue? {
        Catalogue(url: file)
    }

    /// Downloads today's cards and swaps them in. If anything fails, the current catalogue stays.
    public func update(
        using scryfall: ScryfallClient,
        progress: @escaping @Sendable (Progress) -> Void
    ) async throws -> Catalogue {
        progress(.downloading(fraction: 0))
        let bulk = try await scryfall.bulkFile()
        let download = try await scryfall.download(bulk) { progress(.downloading(fraction: $0)) }
        defer { try? FileManager.default.removeItem(at: download) }
        return try await replace(with: download, sourceDate: bulk.updatedAt, progress: progress)
    }

    @concurrent
    func replace(
        with download: URL,
        sourceDate: Date,
        progress: @escaping @Sendable (Progress) -> Void = { _ in }
    ) async throws -> Catalogue {
        progress(.importing(printings: 0))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let new = folder.appending(path: "catalogue-new.sqlite")
        try? FileManager.default.removeItem(at: new) // left by an interrupted update
        defer { try? FileManager.default.removeItem(at: new) }

        try CatalogueImporter.build(from: download, to: new, sourceDate: sourceDate) {
            progress(.importing(printings: $0))
        }
        guard Catalogue(url: new) != nil else { throw CatalogueError.unexpectedFormat }
        _ = try FileManager.default.replaceItemAt(file, withItemAt: new)
        guard let catalogue = open() else { throw CatalogueError.unexpectedFormat }
        return catalogue
    }
}
