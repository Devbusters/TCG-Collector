import CatalogueKit
import SwiftUI

/// What the card says and where it's legal.
struct CardRulesView: View {
    var rules: CardRules
    var flavorText: [String]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(Array(rules.faces.enumerated()), id: \.offset) { index, face in
                    if index > 0 { Divider() }
                    FaceView(face: face, showsName: rules.faces.count > 1,
                             flavorText: flavorText.indices.contains(index) ? flavorText[index] : "")
                }
                if !rules.legalities.isEmpty {
                    Divider()
                    legality
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
        }
    }

    static let formats = [
        ("standard", "Standard"), ("pioneer", "Pioneer"), ("modern", "Modern"),
        ("legacy", "Legacy"), ("vintage", "Vintage"), ("commander", "Commander"),
        ("pauper", "Pauper"), ("brawl", "Brawl"),
    ]

    private var legality: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: 2),
                  alignment: .leading, spacing: 5) {
            ForEach(Self.formats, id: \.0) { id, name in
                let status = rules.legalities[id]
                HStack(spacing: 6) {
                    Image(systemName: status == "legal" ? "checkmark.circle.fill"
                          : status == "restricted" ? "1.circle.fill" : "xmark.circle")
                        .foregroundStyle(status == "legal" ? .green : status == nil ? .secondary : .orange)
                        .accessibilityHidden(true)
                    Text(name)
                    Text(status?.capitalized ?? "Not legal").foregroundStyle(.secondary)
                }
                .font(.callout)
                .accessibilityElement(children: .combine)
            }
        }
    }
}

private struct FaceView: View {
    var face: CardFace
    var showsName: Bool
    var flavorText: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    if showsName { Text(face.name).font(.headline) }
                    if let type = face.type { Text(type).fontWeight(.medium) }
                }
                Spacer()
                if let cost = face.manaCost, !cost.isEmpty { SymbolText(text: cost) }
            }
            if let text = face.text, !text.isEmpty {
                ForEach(Array(text.split(separator: "\n").enumerated()), id: \.offset) { _, paragraph in
                    SymbolText(text: String(paragraph)).fixedSize(horizontal: false, vertical: true)
                }
            }
            if !flavorText.isEmpty {
                // Asterisks mark the words that aren't in italics on the card.
                Text(flavorText.replacing("*", with: "")).italic().foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let stats {
                Text(stats).font(.headline).frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
    }

    private var stats: String? {
        if let power = face.power, let toughness = face.toughness { return "\(power)/\(toughness)" }
        if let loyalty = face.loyalty { return "Loyalty \(loyalty)" }
        return face.defense.map { "Defense \($0)" }
    }
}

struct RulingsView: View {
    var rulings: [Ruling]

    var body: some View {
        if rulings.isEmpty {
            ContentUnavailableView("No rulings for this card", systemImage: "text.book.closed")
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(Array(rulings.enumerated()), id: \.offset) { index, ruling in
                        VStack(alignment: .leading, spacing: 3) {
                            // The date is given once for all the rulings made that day.
                            if index == 0 || rulings[index - 1].date != ruling.date {
                                Text(date(ruling)).font(.headline)
                            }
                            SymbolText(text: ruling.text).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
            }
        }
    }

    private func date(_ ruling: Ruling) -> String {
        (try? Date(ruling.date, strategy: Date.ISO8601FormatStyle(timeZone: .current).year().month().day()))?
            .dayText ?? ruling.date
    }
}
