import Foundation

/// Splits a spreadsheet file into rows. Handles quoted values, and commas, semicolons or tabs.
enum CSVReader {
    struct Row: Equatable {
        /// Where the row starts in the file, counting from 1.
        var line: Int
        var values: [String]
    }

    static func rows(_ data: Data) -> [Row] {
        var bytes = [UInt8](text(data).utf8)
        var firstLine = 1
        // Excel can put the separator on a line of its own.
        if String(decoding: bytes.prefix(4), as: UTF8.self).lowercased() == "sep=" {
            bytes.removeSubrange(..<(bytes.firstIndex(of: UInt8(ascii: "\n")).map { $0 + 1 } ?? bytes.count))
            firstLine = 2
        }
        return split(bytes, separator: separator(in: bytes), firstLine: firstLine)
    }

    private static func text(_ data: Data) -> String {
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]),
           let text = String(data: data, encoding: .utf16) { return text }
        let data = data.starts(with: [0xEF, 0xBB, 0xBF]) ? data.dropFirst(3) : data
        return String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .windowsCP1252)
            ?? String(decoding: data, as: UTF8.self)
    }

    /// Whichever is most common in the first line.
    private static func separator(in bytes: [UInt8]) -> UInt8 {
        let header = bytes.prefix { $0 != UInt8(ascii: "\n") && $0 != UInt8(ascii: "\r") }
        func count(_ byte: UInt8) -> Int { header.count { $0 == byte } }
        return [UInt8(ascii: ","), UInt8(ascii: ";"), UInt8(ascii: "\t")]
            .reduce(UInt8(ascii: ",")) { count($1) > count($0) ? $1 : $0 }
    }

    private static func split(_ bytes: [UInt8], separator: UInt8, firstLine: Int) -> [Row] {
        let quote = UInt8(ascii: "\""), newline = UInt8(ascii: "\n"), carriageReturn = UInt8(ascii: "\r")
        var rows: [Row] = []
        var values: [String] = []
        var value: [UInt8] = []
        var isQuoted = false
        var line = firstLine
        var start = firstLine
        var index = 0

        func endValue() {
            values.append(String(decoding: value, as: UTF8.self))
            value.removeAll(keepingCapacity: true)
        }
        func endRow() {
            endValue()
            if values.contains(where: { !$0.isEmpty }) { rows.append(Row(line: start, values: values)) }
            values = []
        }

        while index < bytes.count {
            let byte = bytes[index]
            let next = index + 1 < bytes.count ? bytes[index + 1] : nil
            if byte == newline || (byte == carriageReturn && next != newline) { line += 1 }
            if isQuoted {
                if byte != quote {
                    value.append(byte)
                } else if next == quote {
                    value.append(quote)
                    index += 1
                } else {
                    isQuoted = false
                }
            } else if byte == quote, value.isEmpty {
                isQuoted = true
            } else if byte == separator {
                endValue()
            } else if byte == newline || byte == carriageReturn {
                if byte == carriageReturn, next == newline {
                    index += 1
                    line += 1
                }
                endRow()
                start = line
            } else {
                value.append(byte)
            }
            index += 1
        }
        if !value.isEmpty || !values.isEmpty { endRow() }
        return rows
    }
}
