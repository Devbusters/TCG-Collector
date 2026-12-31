import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ShoppingListView: View {
    @Bindable var model: ShoppingListModel
    @Environment(\.dismiss) private var dismiss
    @State private var copied: String?

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Missing from \(model.subject)").font(.title2.bold())
                HStack {
                    Picker("Sort by", selection: $model.sort) {
                        ForEach(ShoppingListModel.Sort.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .fixedSize()
                    Text("Up to \(model.session.currency.symbol)")
                    ClearableField("Any price", text: $model.limitText)
                        .frame(width: 100)
                        .help("The most to pay for one card. Cards without a price are left out.")
                    if model.limitIsUnclear {
                        Text("Type an amount, like 2.50").foregroundStyle(.orange)
                    }
                    Spacer()
                    Button("All") { model.includeAll(true) }
                    Button("None") { model.includeAll(false) }
                }
            }
            .padding()
            Divider()
            list.frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            export.padding()
        }
        .frame(width: 640, height: 640)
        .task { await model.load() }
        // What was copied no longer matches what's shown.
        .onChange(of: model.text()) { copied = nil }
    }

    @ViewBuilder private var list: some View {
        let items = model.items
        if let problem = model.problem {
            ContentUnavailableView(
                "Couldn't read the cards", systemImage: "exclamationmark.triangle",
                description: Text(problem))
        } else if !model.hasLoaded {
            ProgressView()
        } else if items.isEmpty {
            ContentUnavailableView("No cards at this price", systemImage: "tag")
        } else {
            List(items) { item in
                Toggle(isOn: Binding { model.isIncluded(item) } set: { model.setIncluded($0, item) }) {
                    HStack {
                        Text(model.mixesSets
                             ? "\(item.card.printing.setCode.uppercased()) \(item.card.printing.collectorNumber)"
                             : item.card.printing.collectorNumber)
                            .lineLimit(1)
                            .foregroundStyle(.secondary)
                            .frame(width: model.mixesSets ? 100 : 50, alignment: .trailing)
                        Text(item.count == 1 ? item.card.printing.name : "\(item.count) × \(item.card.printing.name)")
                            .lineLimit(1)
                        Spacer()
                        Text(item.price?.text(game: model.session.game, currency: model.session.currency)
                             ?? "No price")
                            .foregroundStyle(item.price == nil ? .secondary : .primary)
                    }
                    .monospacedDigit()
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }

    private var export: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(model.summary).font(.headline).monospacedDigit()
            HStack {
                Picker("List for", selection: $model.format) {
                    ForEach(ShoppingFormat.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .fixedSize()
                Toggle(model.format == .cardmarket ? "Include the set's name" : "Include the set and number",
                       isOn: $model.includesSet)
                    .help("Turn this off if the shop doesn't find the cards. It may then suggest any version.")
            }
            Text(model.lines.first.map { "Example: \($0)" } ?? " ")
                .font(.callout.monospaced()).foregroundStyle(.secondary).lineLimit(1)
            Text(advice)
                .font(.footnote).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                if let copied { Label(copied, systemImage: "checkmark.circle.fill") }
                Spacer()
                Button("Save as File…") { save() }.disabled(model.chosen.isEmpty)
                copyButton.disabled(model.chosen.isEmpty)
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
    }

    private var advice: String {
        let prices = "Prices are Scryfall's estimates, not the shop's."
        return switch model.format {
        case .cardmarket:
            "On Cardmarket, open a wants list and choose Add Deck List. It can't tell versions with the same name apart, so check those. \(prices)"
        case .cardTrader:
            "On CardTrader, create a wish list and choose Paste Text. Check that it found every card. \(prices)"
        }
    }

    @ViewBuilder private var copyButton: some View {
        let parts = model.parts
        if parts.count > 1 {
            Menu("Copy List") {
                ForEach(parts, id: \.lowerBound) { part in
                    Button("Lines \(part.lowerBound + 1) to \(part.upperBound)") { copy(part) }
                }
                Divider()
                Button("All \(model.lines.count) lines") { copy(nil) }
            }
            .fixedSize()
            .help("Cardmarket may take only \(model.format.linesPerPaste) lines at a time")
        } else {
            Button("Copy List") { copy(nil) }.keyboardShortcut("c", modifiers: [.command, .shift])
        }
    }

    private func copy(_ part: Range<Int>?) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(model.text(part), forType: .string)
        copied = part.map { "Copied lines \($0.lowerBound + 1) to \($0.upperBound)" } ?? "Copied"
    }

    private func save() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "\(model.subject.replacing("/", with: "-")) missing.txt"
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try Data((model.text() + "\n").utf8).write(to: url, options: .atomic)
            } catch {
                NSAlert(error: error).runModal()
            }
        }
    }
}
