import CatalogueKit
import SwiftUI

struct SearchView: View {
    var catalogue: Catalogue

    @State private var text = ""
    @State private var results: [Printing] = []
    @State private var searched = ""
    @State private var errorMessage: String?
    @FocusState private var isSearching: Bool

    var body: some View {
        VStack(spacing: 0) {
            TextField("Card name, or set and number (lea 161)", text: $text)
                .textFieldStyle(.roundedBorder)
                .controlSize(.large)
                .autocorrectionDisabled()
                .focused($isSearching)
                .padding()
            Divider()
            list
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            Text("\(catalogue.info.printingCount) printings. Card data from Scryfall, \(catalogue.info.sourceDate, format: .dateTime.day().month().year()).")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(8)
        }
        .onAppear { isSearching = true }
        .task(id: text) { await search() }
    }

    @ViewBuilder private var list: some View {
        if let errorMessage {
            ContentUnavailableView("Search failed", systemImage: "exclamationmark.triangle",
                                   description: Text(errorMessage))
        } else if !results.isEmpty {
            List(results) { PrintingRow(printing: $0) }
        } else if searched.isEmpty {
            ContentUnavailableView("Search every Magic card", systemImage: "magnifyingglass")
        } else {
            ContentUnavailableView.search(text: searched)
        }
    }

    private func search() async {
        let query = text.trimmingCharacters(in: .whitespaces)
        do {
            let found = try await catalogue.search(query)
            guard !Task.isCancelled else { return }
            (results, searched, errorMessage) = (found, query, nil)
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
        }
    }
}

private struct PrintingRow: View {
    var printing: Printing

    var body: some View {
        HStack {
            VStack(alignment: .leading) {
                Text(printing.name)
                Text("\(printing.setName), \(String(printing.releasedAt.prefix(4)))")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(printing.finishes.map(\.capitalized).joined(separator: ", "))
                .foregroundStyle(.secondary)
            Text("\(printing.setCode.uppercased()) \(printing.collectorNumber)")
                .monospaced()
                .frame(minWidth: 90, alignment: .trailing)
        }
        .padding(.vertical, 2)
    }
}
