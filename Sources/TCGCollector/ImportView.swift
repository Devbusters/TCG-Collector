import AppKit
import CollectionKit
import SwiftUI

struct ImportView: View {
    @Bindable var model: ImportModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Import \(model.file.lastPathComponent)").font(.title2.bold()).lineLimit(1)
            switch model.stage {
            case .reading:
                waiting("Finding your cards…")
            case .saving, .done:
                waiting("Importing…")
            case .failed(let message):
                ContentUnavailableView(
                    "Couldn't read this file", systemImage: "doc.questionmark",
                    description: Text(message))
            case .ready(let plan):
                preview(plan)
            }
            HStack {
                if let problem = model.problem { Text(problem).foregroundStyle(.red) }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(model.stage == .saving)
                Button("Import") { Task { await model.save() } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!model.canImport)
            }
        }
        .padding(20)
        .frame(width: 600, height: 560)
        .interactiveDismissDisabled(model.stage == .saving)
        .task { await model.read() }
        .onChange(of: model.stage) { if model.stage == .done { dismiss() } }
    }

    private func waiting(_ text: String) -> some View {
        ProgressView(text).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func preview(_ plan: ImportPlan) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Label(found(plan), systemImage: plan.problems.isEmpty ? "checkmark.circle.fill" : "exclamationmark.circle")
                    .font(.headline)
                if let origin = plan.origin {
                    Text("This is a \(origin) export.").foregroundStyle(.secondary)
                }
            }
            if model.ownedCopies > 0, !plan.cards.isEmpty { existingCards(plan) }
            if plan.pricesWithoutCurrency > 0 {
                Picker("The file doesn't say what currency prices are in:", selection: $model.currency) {
                    ForEach(Currency.allCases) { Text($0.name).tag($0) }
                }
                .fixedSize()
            }
            if plan.problems.isEmpty, plan.notes.isEmpty {
                Spacer()
            } else {
                details(plan)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func found(_ plan: ImportPlan) -> String {
        let cards = count(plan.copies, "card")
        return plan.problems.isEmpty
            ? "Found all \(cards), on \(count(plan.lineCount, "line"))."
            : "Found \(cards). \(count(plan.problems.count, "line")) of \(plan.lineCount.formatted()) can't be imported."
    }

    private func existingCards(_ plan: ImportPlan) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("You already have \(count(model.ownedCopies, "card")) in the app. What should happen to them?")
            Picker("Cards already in the app", selection: $model.existing) {
                Text("Keep them, and add the new ones").tag(Optional(ImportModel.Existing.keep))
                Text("Replace them with this file").tag(Optional(ImportModel.Existing.replace))
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()
            Text(consequence(plan))
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func consequence(_ plan: ImportPlan) -> String {
        let undo = "A backup is made first, and you can undo the import until you quit."
        return switch model.existing {
        case nil: "Choose one to continue."
        case .keep where model.sharedCopies > 0:
            "The file also has cards you have \(count(model.sharedCopies, "copy", "copies")) of. If those are the same copies, they will be counted twice. \(undo)"
        case .keep: undo
        case .replace:
            "The \(count(model.ownedCopies, "card")) in the app now will be removed, with their notes, places and prices paid. Decks stay. \(undo)"
        }
    }

    private func details(_ plan: ImportPlan) -> some View {
        List {
            if !plan.problems.isEmpty {
                Section {
                    ForEach(plan.problems) { problem in
                        VStack(alignment: .leading) {
                            Text(problem.name.isEmpty ? "No name" : problem.name)
                            Text("Line \(problem.line.formatted(.number.grouping(.never))): \(problem.reason)")
                                .font(.callout).foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    HStack {
                        Text("Can't be imported")
                        Spacer()
                        Button("Copy") { copy(plan.problems) }
                            .help("Copy these lines, to look into them later")
                    }
                }
            }
            if !plan.notes.isEmpty {
                Section("Changed on the way in") {
                    ForEach(plan.notes) { note in
                        HStack(alignment: .firstTextBaseline) {
                            Text(note.text)
                            Spacer()
                            Text(count(note.lines, "line")).foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                }
            }
        }
        .listStyle(.bordered)
    }

    private func copy(_ problems: [ImportFile.Problem]) {
        let text = problems.map { "Line \($0.line): \($0.name). \($0.reason)" }.joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func count(_ number: Int, _ one: String, _ many: String? = nil) -> String {
        "\(number.formatted()) \(number == 1 ? one : many ?? one + "s")"
    }
}
