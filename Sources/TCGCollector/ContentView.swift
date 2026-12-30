import CatalogueKit
import SwiftUI

struct ContentView: View {
    @State private var model = CatalogueModel()

    var body: some View {
        Group {
            switch model.state {
            case .missing:
                DownloadPrompt(errorMessage: model.errorMessage) {
                    Task { await model.download() }
                }
            case .updating(let progress):
                DownloadProgress(progress: progress)
            case .ready(let catalogue):
                SearchView(catalogue: catalogue)
            }
        }
        .frame(minWidth: 600, minHeight: 400)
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
