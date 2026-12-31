import SwiftUI

/// Card text with symbols like "{T}" drawn as pictures. They are the app's own simple drawings.
struct SymbolText: View {
    var text: String
    var size = 13.0

    var body: some View {
        CardSymbol.split(text).reduce(Text("")) { result, part in
            switch part {
            case .text(let text): Text("\(result)\(text)")
            case .symbol(let symbol):
                Text("\(result)\(Text(Image(nsImage: CardSymbol.image(symbol, size: size + 3))).baselineOffset(-3))")
            }
        }
        .font(.system(size: size))
        .accessibilityLabel(CardSymbol.spoken(text))
    }
}

@MainActor
enum CardSymbol {
    enum Part: Equatable {
        case text(String)
        /// What's between the braces, in capitals.
        case symbol(String)
    }

    nonisolated static func split(_ text: String) -> [Part] {
        var parts: [Part] = []
        var rest = text[...]
        while let match = rest.firstMatch(of: /\{([^{}]+)\}/) {
            if match.range.lowerBound > rest.startIndex {
                parts.append(.text(String(rest[..<match.range.lowerBound])))
            }
            parts.append(.symbol(match.1.uppercased()))
            rest = rest[match.range.upperBound...]
        }
        if !rest.isEmpty { parts.append(.text(String(rest))) }
        return parts
    }

    nonisolated static func spoken(_ text: String) -> String {
        split(text).map {
            switch $0 {
            case .text(let text): text
            case .symbol(let symbol): " \(name(symbol)) "
            }
        }.joined()
    }

    private nonisolated static func name(_ symbol: String) -> String {
        let names = ["W": "white", "U": "blue", "B": "black", "R": "red", "G": "green",
                     "C": "colourless", "P": "Phyrexian", "T": "tap", "Q": "untap", "E": "energy",
                     "S": "snow", "TK": "ticket", "A": "acorn", "CHAOS": "chaos"]
        return symbol.split(separator: "/").map { names[String($0)] ?? String($0) }.joined(separator: " or ")
    }

    private static var images: [String: NSImage] = [:]

    static func image(_ symbol: String, size: Double) -> NSImage {
        let key = "\(symbol) \(size)"
        if let image = images[key] { return image }
        let renderer = ImageRenderer(content: Picture(symbol: symbol, size: size))
        renderer.scale = 3
        let image = renderer.nsImage ?? NSImage()
        images[key] = image
        return image
    }

    /// A coloured disc with a letter, number or icon. Two colours split it in half.
    private struct Picture: View {
        var symbol: String
        var size: Double

        var body: some View {
            let halves = symbol.split(separator: "/").map(String.init)
            let isWide = halves.count == 1 && symbol.count > 2
            ZStack {
                if halves.count > 1 {
                    HStack(spacing: 0) {
                        color(halves[0])
                        color(halves[1] == "P" ? halves[0] : halves[1])
                    }
                } else {
                    color(symbol)
                }
                if halves.count > 1 {
                    HStack(spacing: size * 0.03) {
                        ForEach(Array(halves.enumerated()), id: \.offset) { _, half in
                            letter(half, size * (halves.count > 2 ? 0.38 : 0.52))
                        }
                    }
                } else {
                    letter(symbol, size * (symbol.count > 1 ? 0.55 : 0.72)).padding(.horizontal, isWide ? 3 : 0)
                }
            }
            .frame(width: isWide ? nil : size, height: size)
            .fixedSize(horizontal: isWide, vertical: false)
            .clipShape(.capsule)
            // So a white one can be seen on white.
            .overlay { Capsule().strokeBorder(.black.opacity(0.35), lineWidth: 0.5) }
            .padding(.horizontal, 0.5)
        }

        @ViewBuilder private func letter(_ text: String, _ size: Double) -> some View {
            let icons = ["T": "arrow.turn.up.right", "Q": "arrow.turn.down.left", "E": "bolt.fill",
                         "S": "snowflake", "TK": "ticket.fill"]
            if let icon = icons[text] {
                Image(systemName: icon).font(.system(size: size * 0.9, weight: .bold)).foregroundStyle(.black)
            } else {
                Text(text == "P" ? "Φ" : text)
                    .font(.system(size: size, weight: .bold)).foregroundStyle(.black)
            }
        }

        private func color(_ symbol: String) -> Color {
            switch symbol {
            case "W": Color(red: 0.97, green: 0.95, blue: 0.78)
            case "U": Color(red: 0.62, green: 0.82, blue: 0.94)
            case "B": Color(red: 0.72, green: 0.67, blue: 0.70)
            case "R": Color(red: 0.95, green: 0.62, blue: 0.51)
            case "G": Color(red: 0.59, green: 0.80, blue: 0.64)
            default: Color(red: 0.80, green: 0.78, blue: 0.76)
            }
        }
    }
}
