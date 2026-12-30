import SwiftUI

struct WorkspaceView: View {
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
                AddCardsView(model: workspace.addCards)
                    .onAppear { workspace.addCards.refreshRecent() }
            case .collection:
                CollectionView(model: workspace.collection) { workspace.screen = .add }
            }
        }
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Screen", selection: $workspace.screen) {
                    ForEach(Workspace.Screen.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
        }
    }
}
