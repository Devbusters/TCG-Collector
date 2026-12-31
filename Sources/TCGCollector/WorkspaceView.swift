import SwiftUI

struct WorkspaceView: View {
    var app: AppModel
    @Bindable var workspace: Workspace

    var body: some View {
        VStack(spacing: 0) {
            if let problem = workspace.session.backupProblem {
                Label(problem, systemImage: "externaldrive.badge.exclamationmark")
                    .foregroundStyle(.orange)
                    .padding(8)
                    .frame(maxWidth: .infinity)
                Divider()
            }
            switch workspace.screen {
            case .add:
                AddCardsView(model: workspace.addCards) { workspace.showDetails(of: $0) }
                    .onAppear { workspace.addCards.refreshRecent() }
            case .collection:
                CollectionView(
                    model: workspace.collection,
                    sets: workspace.sets,
                    addCards: { workspace.screen = .add },
                    importCards: { workspace.chooseImport() },
                    showDetails: { workspace.showDetails(of: $0) })
            case .decks:
                DecksView(model: workspace.decks) { workspace.showDetails(of: $0) }
            case .finance:
                FinanceView(model: workspace.finance) { workspace.showDetails(of: $0) }
            }
            UpdateBar(app: app)
        }
        .sheet(item: $workspace.detail) { CardDetailView(model: $0) }
        .sheet(item: $workspace.importing) { ImportView(model: $0) }
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Screen", selection: $workspace.screen) {
                    ForEach(Workspace.Screen.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            ToolbarItem(placement: .primaryAction) {
                Button("Update Prices", systemImage: "arrow.clockwise") {
                    Task { await app.updateCatalogue() }
                }
                .disabled(app.update.isRunning)
                .help("Get the latest prices and cards. Yours are from \(workspace.catalogue.info.sourceDate.dayText).")
            }
            ToolbarItem(placement: .primaryAction) {
                @Bindable var session = workspace.session
                Picker("Currency", selection: $session.currency) {
                    ForEach(Currency.allCases) {
                        Text($0.symbol).accessibilityLabel($0.name).tag($0)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .help("Show prices in euros or US dollars")
            }
        }
    }
}
