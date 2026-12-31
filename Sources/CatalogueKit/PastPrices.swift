import Foundation

/// The last 90 days of prices, read from MTGJSON's AllPrices file.
///
/// Of the shops in it, only Cardmarket and TCGplayer are kept, because Scryfall's prices are
/// theirs too. That lets both sources share one chart.
struct PastPrices {
    struct Key: Hashable {
        /// The place of the printing in the list that was asked for.
        var printing: Int32
        var finish: UInt8
        var currency: UInt8

        var finishName: String { PastPrices.finishes[Int(finish)] }
        var currencyName: String { PastPrices.currencies[Int(currency)] }
    }

    struct Price: Equatable {
        /// As `PriceHistory` counts days.
        var day: Int32
        var cents: Int32
    }

    static let finishes = ["nonfoil", "foil", "etched"]
    static let currencies = ["EUR", "USD"]

    /// Oldest first.
    private(set) var series: [Key: [Price]] = [:]
    /// The days with prices for most cards in both currencies, oldest first.
    private(set) var days: [Int] = []

    /// - Parameter places: which printing each of MTGJSON's IDs is for. Others are left out.
    init(_ file: URL, places: [UUID: Int], progress: (Double) -> Void = { _ in }) throws {
        var parser = Parser(places: places)
        try XZReader.read(file, progress: progress) { try parser.read($0) }
        guard parser.isComplete, !parser.series.isEmpty else { throw CatalogueError.unexpectedFormat }
        series = parser.series
        // A day when one of the shops was hardly read would look like cards lost their price.
        var covered = Set(parser.counts.flatMap(\.keys))
        for counts in parser.counts {
            let sizes = counts.values.sorted()
            guard !sizes.isEmpty else { throw CatalogueError.unexpectedFormat }
            let usual = sizes[sizes.count / 2]
            covered = covered.filter { counts[$0, default: 0] * 2 >= usual }
        }
        days = covered.sorted().map(Int.init)
        guard !days.isEmpty else { throw CatalogueError.unexpectedFormat }
    }

    /// Reads `{"data": {id: {"paper": {shop: {"retail": {finish: {day: price}}}}}}}` as it comes
    /// in. The file is over a gigabyte, so nothing that isn't needed is kept.
    private struct Parser {
        private enum Name: UInt8 { case other, data, paper, cardmarket, tcgplayer, retail, currency, normal, foil, etched }

        let places: [UUID: Int]
        var series: [Key: [Price]] = [:]
        /// How many prices each day has, by currency.
        var counts: [[Int32: Int]] = [[:], [:]]
        private var path: [Name] = []
        private var printing: Int32?
        /// A string or number that's being read, which can start in one piece and end in the next.
        private var token: [UInt8] = []
        private var isInString = false
        private var isEscaped = false
        private var name = Name.other
        private var day: Int32?
        private var isValue = false
        private var hasEnded = false
        private var prices: [Price] = []

        var isComplete: Bool { hasEnded }

        init(places: [UUID: Int]) {
            self.places = places
            series.reserveCapacity(places.count * 3)
            token.reserveCapacity(64)
        }

        mutating func read(_ bytes: UnsafeBufferPointer<UInt8>) throws {
            for byte in bytes {
                if isInString {
                    if isEscaped { isEscaped = false } else if byte == UInt8(ascii: "\\") {
                        isEscaped = true
                    } else if byte == UInt8(ascii: "\"") {
                        isInString = false
                        if isValue { try finishText() } else { finishKey() }
                        continue
                    }
                    token.append(byte)
                    continue
                }
                switch byte {
                case UInt8(ascii: "\""):
                    isInString = true
                    token.removeAll(keepingCapacity: true)
                case UInt8(ascii: ":"):
                    isValue = true
                    token.removeAll(keepingCapacity: true)
                case UInt8(ascii: "{"):
                    // The outermost object has no name.
                    path.append(path.isEmpty ? .other : name)
                    isValue = false
                    prices.removeAll(keepingCapacity: true)
                case UInt8(ascii: ","), UInt8(ascii: "}"):
                    if isValue { finishNumber() }
                    isValue = false
                    if byte == UInt8(ascii: "}") {
                        finishObject()
                        guard path.popLast() != nil else { throw CatalogueError.unexpectedFormat }
                        hasEnded = path.isEmpty
                    }
                case UInt8(ascii: " "), UInt8(ascii: "\n"), UInt8(ascii: "\r"), UInt8(ascii: "\t"): break
                default: token.append(byte)
                }
            }
        }

        // Counting the outermost object: 1 data, 2 ID, 3 paper, 4 shop, 5 retail, 6 finish.
        private var currency: UInt8? {
            guard printing != nil, path.count > 4, path[3] == .paper else { return nil }
            return path[4] == .cardmarket ? 0 : path[4] == .tcgplayer ? 1 : nil
        }

        private mutating func finishKey() {
            switch path.count {
            case 2 where path[1] == .data:
                printing = Self.id(token).flatMap { places[$0] }.map(Int32.init)
                name = .other
            case 7: day = Self.day(token)
            default:
                name = token.withUnsafeBytes { key in
                    func isKey(_ text: StaticString) -> Bool {
                        key.count == text.utf8CodeUnitCount && memcmp(key.baseAddress!, text.utf8Start, key.count) == 0
                    }
                    if key.isEmpty { return .other }
                    if isKey("data") { return .data }
                    if isKey("paper") { return .paper }
                    if isKey("cardmarket") { return .cardmarket }
                    if isKey("tcgplayer") { return .tcgplayer }
                    if isKey("retail") { return .retail }
                    if isKey("currency") { return .currency }
                    if isKey("normal") { return .normal }
                    if isKey("foil") { return .foil }
                    if isKey("etched") { return .etched }
                    return .other
                }
            }
        }

        /// Another currency than the shop has always used would make every price wrong.
        private mutating func finishText() throws {
            if path.count == 5, name == .currency, let currency,
               String(decoding: token, as: UTF8.self) != PastPrices.currencies[Int(currency)] {
                throw CatalogueError.unexpectedFormat
            }
            isValue = false
        }

        private mutating func finishNumber() {
            guard path.count == 7, path[5] == .retail, currency != nil, let day,
                  let cents = Self.cents(token) else { return }
            prices.append(Price(day: day, cents: cents))
        }

        private mutating func finishObject() {
            guard path.count == 7, path[5] == .retail, let currency, let printing, !prices.isEmpty
            else { return }
            let finish: UInt8
            switch path[6] {
            case .normal: finish = 0
            case .foil: finish = 1
            case .etched: finish = 2
            default: return
            }
            let key = Key(printing: printing, finish: finish, currency: currency)
            // Each side of a card gives the same prices again.
            guard series[key] == nil else { return }
            if zip(prices, prices.dropFirst()).contains(where: { $0.day >= $1.day }) {
                prices.sort { $0.day < $1.day }
            }
            for price in prices { counts[Int(currency)][price.day, default: 0] += 1 }
            series[key] = prices
        }

        private static func digit(_ byte: UInt8) -> Int32? {
            byte >= 48 && byte <= 57 ? Int32(byte - 48) : nil
        }

        private static func id(_ text: [UInt8]) -> UUID? {
            UUID(uuidString: String(decoding: text, as: UTF8.self))
        }

        /// Reads "2026-12-30".
        private static func day(_ text: [UInt8]) -> Int32? {
            guard text.count == 10 else { return nil }
            func number(_ range: Range<Int>) -> Int32? {
                var value: Int32 = 0
                for index in range {
                    guard let digit = digit(text[index]) else { return nil }
                    value = value * 10 + digit
                }
                return value
            }
            guard let year = number(0..<4), let month = number(5..<7), let day = number(8..<10),
                  (2020...2190).contains(year), (1...12).contains(month), (1...31).contains(day) else { return nil }
            // Counts from 1 March, so a leap day comes at the end of its year.
            let (y, m) = month > 2 ? (year, month - 3) : (year - 1, month + 9)
            let era = 365 * y + y / 4 - y / 100 + y / 400 + (153 * m + 2) / 5 + day - 1
            return era - 737_730 // 1 January 2020
        }

        /// Nil for null, or an amount no card costs.
        private static func cents(_ text: [UInt8]) -> Int32? {
            var whole: Int32 = 0
            var decimals = -1
            for byte in text {
                if byte == UInt8(ascii: "."), decimals < 0 { decimals = 0; continue }
                // Anything unusual, like 1e-05 or a third decimal, takes the slow way.
                guard let digit = digit(byte), decimals < 2, whole < 20_000_000 else { return slowCents(text) }
                whole = whole * 10 + digit
                if decimals >= 0 { decimals += 1 }
            }
            guard !text.isEmpty else { return nil }
            return decimals <= 0 ? whole * 100 : decimals == 1 ? whole * 10 : whole
        }

        private static func slowCents(_ text: [UInt8]) -> Int32? {
            guard let value = Double(String(decoding: text, as: UTF8.self)), value >= 0, value < 10_000_000
            else { return nil }
            return Int32((value * 100).rounded())
        }
    }
}
