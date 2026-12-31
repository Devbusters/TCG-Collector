import Foundation

/// Keeps the catalogue file on disk and replaces it with a fresh download.
public struct CatalogueStore: Sendable {
    public enum Progress: Sendable, Equatable {
        case downloading(fraction: Double)
        case importing(printings: Int)
    }

    private let folder: URL
    private let included: URL?
    private var file: URL { folder.appending(path: "catalogue.sqlite") }

    /// - Parameters:
    ///   - folder: where downloaded catalogues go.
    ///   - included: the catalogue that came with the app, if any. It's never changed.
    public init(folder: URL, included: URL? = nil) {
        self.folder = folder
        self.included = included
    }

    /// The newest catalogue this version can use, downloaded or included with the app.
    public func open() -> Catalogue? {
        let downloaded = Catalogue(url: file)
        guard let included = included.flatMap(Catalogue.init) else { return downloaded }
        guard let downloaded else { return included }
        return Self.isNewer(included.info.sourceDate, than: downloaded.info.sourceDate)
            ? included : downloaded
    }

    /// Downloads today's cards and prices and swaps them in. If anything fails, the current
    /// catalogue stays.
    /// - Parameter current: the date of the catalogue in use. If Scryfall has nothing newer, this
    ///   returns nil without downloading the cards again.
    public func update(
        using scryfall: ScryfallClient,
        ifNewerThan current: Date? = nil,
        progress: @escaping @Sendable (Progress) -> Void
    ) async throws -> Catalogue? {
        progress(.downloading(fraction: 0))
        let bulk = try await scryfall.bulkFile(.cards)
        guard Self.isNewer(bulk.updatedAt, than: current) else { return nil }
        let icons = try await scryfall.setIcons()
        let rulings = try await scryfall.download(try await scryfall.bulkFile(.rulings))
        defer { try? FileManager.default.removeItem(at: rulings) }
        let download = try await scryfall.download(bulk) { progress(.downloading(fraction: $0)) }
        defer { try? FileManager.default.removeItem(at: download) }
        return try await replace(
            with: download, rulings: rulings, icons: icons, sourceDate: bulk.updatedAt, progress: progress)
    }

    /// Dates are saved to the millisecond, so a tiny difference means the same file.
    static func isNewer(_ date: Date, than current: Date?) -> Bool {
        current.map { date.timeIntervalSince($0) > 1 } ?? true
    }

    @concurrent
    func replace(
        with download: URL,
        rulings: URL? = nil,
        icons: [String: String] = [:],
        sourceDate: Date,
        progress: @escaping @Sendable (Progress) -> Void = { _ in }
    ) async throws -> Catalogue {
        progress(.importing(printings: 0))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let new = folder.appending(path: "catalogue-new.sqlite")
        try? FileManager.default.removeItem(at: new) // left by an interrupted update
        defer { try? FileManager.default.removeItem(at: new) }

        try CatalogueImporter.build(from: download, rulings: rulings, icons: icons, to: new, sourceDate: sourceDate) {
            progress(.importing(printings: $0))
        }
        guard Catalogue(url: new) != nil else { throw CatalogueError.unexpectedFormat }
        _ = try FileManager.default.replaceItemAt(file, withItemAt: new)
        guard let catalogue = Catalogue(url: file) else { throw CatalogueError.unexpectedFormat }
        return catalogue
    }
}
