import Compression
import Foundation

/// Unpacks an .xz file piece by piece, because the whole of it wouldn't fit in memory.
struct XZReader {
    private static let pieceSize = 1 << 20

    /// - Parameters:
    ///   - use: called with each unpacked piece, in order.
    ///   - progress: called with how much of the file has been read, from 0 to 1.
    static func read(
        _ file: URL, progress: (Double) -> Void = { _ in },
        use: (UnsafeBufferPointer<UInt8>) throws -> Void
    ) throws {
        let packed = try Data(contentsOf: file, options: .mappedIfSafe)
        guard !packed.isEmpty else { throw CatalogueError.unreadableDownload }
        let output = UnsafeMutablePointer<UInt8>.allocate(capacity: pieceSize)
        defer { output.deallocate() }
        try packed.withUnsafeBytes { (input: UnsafeRawBufferPointer) in
            let source = input.bindMemory(to: UInt8.self).baseAddress!
            var stream = compression_stream(
                dst_ptr: output, dst_size: pieceSize, src_ptr: source, src_size: packed.count, state: nil)
            guard compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, COMPRESSION_LZMA) == COMPRESSION_STATUS_OK
            else { throw CatalogueError.unreadableDownload }
            defer { compression_stream_destroy(&stream) }
            stream.src_ptr = source
            stream.src_size = packed.count
            while true {
                try Task.checkCancellation()
                stream.dst_ptr = output
                stream.dst_size = pieceSize
                let status = compression_stream_process(&stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                let count = pieceSize - stream.dst_size
                // Without its end, the file never says it's finished.
                guard status != COMPRESSION_STATUS_ERROR, count > 0 || status == COMPRESSION_STATUS_END
                else { throw CatalogueError.unreadableDownload }
                if count > 0 { try use(UnsafeBufferPointer(start: output, count: count)) }
                progress(1 - Double(stream.src_size) / Double(packed.count))
                if status == COMPRESSION_STATUS_END { return }
            }
        }
    }
}
