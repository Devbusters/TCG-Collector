import CatalogueKit
import SwiftUI

struct ContentView: View {
    var model: AppModel

    var body: some View {
        Group {
            switch model.state {
            case .opening:
                ProgressView()
            case .missingCatalogue:
                DownloadPrompt(errorMessage: model.downloadError) {
                    Task { await model.download() }
                }
            case .updating(let progress):
                DownloadProgress(progress: progress)
            case .ready(let workspace):
                WorkspaceView(app: model, workspace: workspace)
                    .environment(\.imageStore, model.images)
            case .failed(let message):
                ContentUnavailableView(
                    "Your collection couldn't be opened", systemImage: "exclamationmark.triangle",
                    description: Text(message))
                    .textSelection(.enabled)
            }
        }
        .frame(minWidth: 800, maxWidth: .infinity, minHeight: 500, maxHeight: .infinity)
        .task {
            await model.start()
            await model.keepUpToDate()
        }
    }
}

// Written out because the @Entry macro needs full Xcode to build.
private struct ImageStoreKey: EnvironmentKey {
    static let defaultValue: ImageStore? = nil
}

extension EnvironmentValues {
    var imageStore: ImageStore? {
        get { self[ImageStoreKey.self] }
        set { self[ImageStoreKey.self] = newValue }
    }
}

private struct DownloadPrompt: View {
    var errorMessage: String?
    var download: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label("Get the card catalogue", systemImage: "square.and.arrow.down")
        } description: {
            Text("Downloads about 60 MB of Magic card data from Scryfall. After that, search works offline.")
            if let errorMessage {
                Text(errorMessage).foregroundStyle(.red)
            }
        } actions: {
            Button("Download", action: download)
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
        }
    }
}

private struct DownloadProgress: View {
    var progress: CatalogueStore.Progress

    var body: some View {
        Group {
            switch progress {
            case .downloading(let fraction):
                ProgressView("Downloading cards…", value: min(max(fraction, 0), 1))
            case .importing(let printings):
                ProgressView {
                    Text("Adding cards: \(printings)").monospacedDigit()
                }
            }
        }
        .frame(maxWidth: 320)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
