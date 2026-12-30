import AppKit
import CatalogueKit
import CryptoKit
import Foundation

/// Card images, downloaded when first shown and then kept on disk.
actor ImageStore {
    private let folder: URL
    private let scryfall: ScryfallClient
    private let memory = NSCache<NSString, NSImage>()
    private var loading: [String: Task<NSImage?, Never>] = [:]

    init(folder: URL, scryfall: ScryfallClient) {
        self.folder = folder
        self.scryfall = scryfall
        memory.countLimit = 150
    }

    /// Returns nil when the image isn't on disk and can't be downloaded.
    func image(at address: String) async -> NSImage? {
        if let image = memory.object(forKey: address as NSString) { return image }
        if let task = loading[address] { return await task.value }
        let task = Task { await load(address) }
        loading[address] = task
        let image = await task.value
        loading[address] = nil
        if let image { memory.setObject(image, forKey: address as NSString) }
        return image
    }

    private func load(_ address: String) async -> NSImage? {
        // The address changes when Scryfall replaces an image, so it identifies the file.
        let name = SHA256.hash(data: Data(address.utf8)).map { String(format: "%02x", $0) }.joined()
        let file = folder.appending(path: name)
        if let data = try? Data(contentsOf: file), let image = NSImage(data: data) { return image }
        guard let url = URL(string: address), let data = try? await scryfall.data(from: url),
              let image = NSImage(data: data) else { return nil }
        prepareFolder()
        try? data.write(to: file, options: .atomic)
        return image
    }

    private func prepareFolder() {
        guard !FileManager.default.fileExists(atPath: folder.path) else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Images can be downloaded again, so they don't need space in Time Machine.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var folder = folder
        try? folder.setResourceValues(values)
    }
}
