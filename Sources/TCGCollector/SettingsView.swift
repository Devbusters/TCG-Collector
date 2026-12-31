import CatalogueKit
import SwiftUI

struct SettingsView: View {
    @Bindable var app: AppModel
    @State private var history: PriceHistory.Summary?

    var body: some View {
        Form {
            if let workspace = app.workspace {
                @Bindable var session = workspace.session
                Section("Prices") {
                    Picker("Currency", selection: $session.currency) {
                        ForEach(Currency.allCases) { Text("\($0.name) (\($0.symbol))").tag($0) }
                    }
                }
                Section {
                    LabeledContent("Current data") {
                        Text("\(workspace.catalogue.info.sourceDate.dayText), \(workspace.catalogue.info.printingCount) printings")
                    }
                    Toggle("Update every day while the app is open", isOn: $app.updatesDaily)
                    LabeledContent {
                        Button("Update Now") { Task { await app.updateCatalogue() } }
                            .disabled(app.update.isRunning)
                    } label: {
                        UpdateStatus(update: app.update)
                    }
                } header: {
                    Text("Cards and prices")
                } footer: {
                    Text("Each update downloads about 60 MB from Scryfall.")
                        .foregroundStyle(.secondary)
                }
                Section {
                    LabeledContent("Recorded", value: recorded)
                    if let size = app.priceHistorySize {
                        LabeledContent("Size", value: size.formatted(.byteCount(style: .file)))
                    }
                    if app.canFillHistory {
                        LabeledContent {
                            Button("Add Missing Days") { Task { await app.fillHistory() } }
                                .disabled(app.filling.isRunning)
                        } label: {
                            FillingStatus(filling: app.filling)
                        }
                    }
                    if let problem = app.historyProblem {
                        Label(problem, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                } header: {
                    Text("Price history")
                } footer: {
                    Text("Every update adds that day's prices for all cards. If days from the last 90 are missing, it also gets those from MTGJSON, which downloads about 50 MB. Older days can't be added later. Nothing is deleted.")
                        .foregroundStyle(.secondary)
                }
                Section("Backups") {
                    LabeledContent("Latest backup") {
                        if let date = session.latestBackup {
                            Text(date.formatted(date: .long, time: .shortened))
                        } else {
                            Text("None yet")
                        }
                    }
                    LabeledContent("Kept for the last 30 days with changes") {
                        Button("Show in Finder") { session.showBackups() }
                    }
                }
            } else {
                Text("Settings are available once the card catalogue is downloaded.")
            }
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 680)
        .task(id: app.historyVersion) { history = await app.priceHistorySummary() }
    }

    private var recorded: String {
        guard let history else { return "Nothing yet" }
        let first = history.first.formatted(PriceHistory.dayStyle)
        return history.days == 1 ? "1 day, \(first)" : "\(history.days) days since \(first)"
    }
}

/// What the current or latest update is doing, in one line.
struct UpdateStatus: View {
    var update: AppModel.Update

    var body: some View {
        switch update {
        case .idle: Text("Check for new cards and prices")
        case .running(.downloading(let fraction)):
            ProgressView("Downloading cards and prices…", value: min(max(fraction, 0), 1))
        case .running(.importing(let printings)):
            HStack {
                ProgressView().controlSize(.small)
                Text("Reading cards and prices: \(printings)").monospacedDigit()
            }
        case .finished(let message):
            Label(message, systemImage: "checkmark.circle.fill")
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
    }
}

/// What adding past prices is doing, in one line.
struct FillingStatus: View {
    var filling: AppModel.Filling

    var body: some View {
        switch filling {
        case .idle: Text("Get days from the last 90 that are missing")
        case .running(.downloading(let fraction)):
            ProgressView("Downloading past prices…", value: min(max(fraction, 0), 1))
        case .running(.reading(let fraction)):
            ProgressView("Reading past prices…", value: min(max(fraction, 0), 1))
        case .running(.saving):
            HStack {
                ProgressView().controlSize(.small)
                Text("Saving past prices…")
            }
        case .finished(let message):
            Label(message, systemImage: "checkmark.circle.fill")
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
    }
}

/// Offers an update when the catalogue is getting old, then shows how it's going. You can keep
/// adding cards meanwhile.
struct UpdateBar: View {
    var app: AppModel

    var body: some View {
        if app.filling != .idle {
            bar {
                FillingStatus(filling: app.filling)
                Spacer()
                if case .failed = app.filling {
                    Button("Try Again") { Task { await app.fillHistory() } }
                }
                if !app.filling.isRunning { Button("Dismiss") { app.dismissUpdate() } }
            }
        } else if app.update != .idle {
            bar {
                UpdateStatus(update: app.update)
                Spacer()
                if case .failed = app.update { updateButton("Try Again") }
                if !app.update.isRunning {
                    Button("Dismiss") { app.dismissUpdate() }
                }
            }
        } else if app.offersUpdate, let date = app.workspace?.catalogue.info.sourceDate {
            bar {
                Text("Your cards and prices are from \(date.dayText).")
                Spacer()
                updateButton("Update")
                Button("Not Now") { app.dismissUpdate() }
            }
        }
    }

    private func updateButton(_ title: String) -> some View {
        Button(title) { Task { await app.updateCatalogue() } }
    }

    private func bar(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(spacing: 0) {
            Divider()
            HStack(content: content).padding(.horizontal).padding(.vertical, 8)
        }
    }
}
