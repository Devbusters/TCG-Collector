import CatalogueKit
import SwiftUI

/// A picture that isn't a whole card, such as a set's symbol. Empty until it's there.
private struct StoredImage<Content: View>: View {
    var address: String?
    @ViewBuilder var content: (Image) -> Content

    @Environment(\.imageStore) private var store
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            Color.clear
            if let image { content(Image(nsImage: image)) }
        }
        .accessibilityHidden(true) // the text beside it says the same
        .task(id: address) {
            image = nil
            guard let address, let loaded = await store?.image(at: address), !Task.isCancelled else { return }
            image = loaded
        }
    }
}

/// A set's symbol, in the colour of the text.
struct SetSymbol: View {
    var set: CardSet
    var size = 26.0

    var body: some View {
        StoredImage(address: set.icon) {
            $0.renderingMode(.template).resizable().aspectRatio(contentMode: .fit)
        }
        .frame(width: size, height: size)
    }
}

/// The art of one of a deck's cards. Its artist is named in the help, as Scryfall asks.
struct DeckPicture: View {
    var printing: Printing?

    var body: some View {
        StoredImage(address: printing?.images.first?.art) {
            $0.resizable().aspectRatio(contentMode: .fill)
        }
        .frame(width: 46, height: 34)
        .background {
            ZStack {
                Rectangle().fill(.quaternary)
                Image(systemName: "rectangle.stack").foregroundStyle(.secondary)
            }
        }
        .clipShape(.rect(cornerRadius: 5))
        .help(printing.map { "\($0.name)\($0.artist.map { ", art by \($0)" } ?? "")" } ?? "")
    }
}
