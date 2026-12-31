import SwiftUI

/// Shows which filters can be typed in a search.
struct SearchHelpButton: View {
    /// Whether the search is in the collection, which has filters of its own.
    var isCollection = false
    @State private var isShown = false

    var body: some View {
        Button { isShown = true } label: {
            Label("Search filters", systemImage: "questionmark.circle").labelStyle(.iconOnly)
        }
        .buttonStyle(.borderless)
        .help("What you can type in the search")
        .popover(isPresented: $isShown) {
            ScrollView { content.padding() }.frame(width: 470, height: 520)
        }
    }

    private static let filters = [
        ("t:goblin", "Type"), ("o:\"draw a card\"", "Rules text. ~ is the card's own name"),
        ("kw:flying", "Keyword"), ("c:rg", "Has these colours. c=rg is exactly these, c:m is multicolour"),
        ("id<=esper", "Fits a commander's colours"), ("m:{W/U}", "Mana cost"),
        ("mv<=3", "Mana value"), ("pow>=4, tou, loy", "Power, toughness, loyalty. Also pow>tou"),
        ("r>=rare", "Rarity"), ("s:mh3", "Set, by code or name"), ("cn:161", "Collector number"),
        ("legal:modern", "Legal in a format. Also f:, banned: and restricted:"),
        ("eur<2", "Price. Also usd"), ("year>=2020", "When it was released"),
        ("a:\"rebecca guay\"", "Artist"), ("ft:fire", "Story text"),
        ("is:foil", "Also etched, commander, permanent, spell, historic, vanilla, hybrid, phyrexian, reprint"),
    ]

    private static let collectionFilters = [
        ("place:box", "The binder or box. place:none is without one"), ("lang:pt", "Your copy's language"),
        ("cond:NM", "Condition"), ("qty>4", "How many copies"), ("paid>10", "What you paid for each"),
        ("note:signed", "Your notes"),
    ]

    private static let allCardsFilters = [
        ("is:owned", "Cards in your collection. -is:owned is the rest"),
        ("unique:prints", "Every printing, not one for each card"),
    ]

    private var content: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Search filters").font(.headline)
            Text("Type them after or instead of a name. All of them have to match.")
            table(Self.filters)
            Divider()
            table(isCollection ? Self.collectionFilters : Self.allCardsFilters)
            Divider()
            table([("-t:land", "Leaves out what matches"), ("t:elf or t:dwarf", "Either one"),
                   ("(c:r or c:g) mv=1", "Brackets group filters"), ("!\"Fire // Ice\"", "The exact name")])
            Text("These are the same as on Scryfall, which has more of them.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func table(_ rows: [(String, String)]) -> some View {
        Grid(alignment: .topLeading, horizontalSpacing: 16, verticalSpacing: 6) {
            ForEach(rows, id: \.0) { row in
                GridRow {
                    Text(row.0).font(.callout.monospaced()).textSelection(.enabled)
                    Text(row.1).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}
