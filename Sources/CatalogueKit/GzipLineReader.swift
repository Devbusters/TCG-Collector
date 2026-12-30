import Foundation
import zlib

/// Reads a gzipped text file line by line, without unpacking it to disk.
final class GzipLineReader {
    private let file: gzFile
    private var buffer = [CChar](repeating: 0, count: 1 << 16)

    init(url: URL) throws {
        guard let file = gzopen(url.path, "rb") else {
            throw CatalogueError.unreadableDownload
        }
        gzbuffer(file, 1 << 18)
        self.file = file
    }

    deinit { gzclose(file) }

    /// The next line without its newline, or nil at the end of the file.
    /// Throws if the file is damaged or cut short.
    func next() throws -> Data? {
        var line = Data()
        while gzgets(file, &buffer, Int32(buffer.count)) != nil {
            let length = strlen(buffer)
            buffer.withUnsafeBytes { line.append(contentsOf: $0.prefix(length)) }
            if line.last == UInt8(ascii: "\n") {
                line.removeLast()
                return line
            }
        }
        var status: Int32 = 0
        _ = gzerror(file, &status)
        guard status == Z_OK || status == Z_STREAM_END else {
            throw CatalogueError.unreadableDownload
        }
        return line.isEmpty ? nil : line
    }
}
