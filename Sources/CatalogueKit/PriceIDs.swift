import CryptoKit
import Foundation

/// Finds the printing a price from MTGJSON belongs to. It has card IDs of its own.
///
/// Since 2025 those are worked out from Scryfall's ID. Older ones follow no rule, so they come
/// from a table that is included with the app. MTGJSON no longer changes it.
public struct PriceIDs: Sendable {
    /// MTGJSON's table, at the version the app was checked with.
    public static let legacyTable = URL(string: """
        https://raw.githubusercontent.com/mtgjson/mtgjson/c8c36c5cec4509e6d1ce443868357ffafa213646\
        /mtgjson5/resources/legacy_mtgjson_v5_uuid_mapping.json
        """)!

    /// Pairs of 16 bytes: MTGJSON's ID, then Scryfall's.
    private let table: Data

    /// - Parameter table: a file `makeTable` wrote.
    public init(table: URL) throws {
        self.table = try Data(contentsOf: table)
        guard !self.table.isEmpty, self.table.count.isMultiple(of: 32) else {
            throw CatalogueError.unexpectedFormat
        }
    }

    /// Makes the smaller table the app includes.
    /// - Parameter legacy: MTGJSON's own, which has an ID for each side of a card.
    public static func makeTable(from legacy: Data) throws -> Data {
        let cards = try JSONDecoder().decode([String: [String: String]].self, from: legacy)
        var table = Data(capacity: cards.count * 34)
        for (scryfall, sides) in cards.sorted(by: { $0.key < $1.key }) {
            for (_, id) in sides.sorted(by: { $0.key < $1.key }) {
                guard let from = UUID(uuidString: id), let to = UUID(uuidString: scryfall)
                else { throw CatalogueError.unexpectedFormat }
                withUnsafeBytes(of: from.uuid) { table.append(contentsOf: $0) }
                withUnsafeBytes(of: to.uuid) { table.append(contentsOf: $0) }
            }
        }
        return table
    }

    /// The place in `printings` for each of MTGJSON's IDs.
    /// - Parameter printings: Scryfall's IDs.
    func places(of printings: [String]) -> [UUID: Int] {
        var known: [UUID: Int] = [:]
        for (place, id) in printings.enumerated() { UUID(uuidString: id).map { known[$0] = place } }
        var places: [UUID: Int] = [:]
        places.reserveCapacity(printings.count * 2)
        var old: Set<Int> = []
        table.withUnsafeBytes { bytes in
            for start in stride(from: 0, to: bytes.count, by: 32) {
                func id(_ offset: Int) -> UUID {
                    UUID(uuid: bytes.loadUnaligned(fromByteOffset: start + offset, as: uuid_t.self))
                }
                guard let place = known[id(16)] else { continue }
                places[id(0)] = place
                old.insert(place)
            }
        }
        for (place, id) in printings.enumerated() where !old.contains(place) {
            for side in ["a", "b"] { places[Self.id(ofPrinting: id, side: side)] = place }
        }
        return places
    }

    /// A version 5 UUID in the DNS namespace, as MTGJSON makes them.
    static func id(ofPrinting id: String, side: String) -> UUID {
        let namespace: [UInt8] = [
            0x6b, 0xa7, 0xb8, 0x10, 0x9d, 0xad, 0x11, 0xd1, 0x80, 0xb4, 0x00, 0xc0, 0x4f, 0xd4, 0x30, 0xc8,
        ]
        var hash = Array(Insecure.SHA1.hash(data: namespace + Array((id + side).utf8)).prefix(16))
        hash[6] = hash[6] & 0x0F | 0x50
        hash[8] = hash[8] & 0x3F | 0x80
        return hash.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
    }
}
