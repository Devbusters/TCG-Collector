import CatalogueKit
import SwiftUI

/// A card's front, or its name, set and number when there's no image to show.
/// Scryfall doesn't allow cropping, covering or stretching card images.
struct CardImage: View {
    var printing: Printing

    @Environment(\.imageStore) private var store
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            } else {
                RoundedRectangle(cornerRadius: 6).fill(.quaternary)
                Text("\(printing.name)\n\(printing.setCode.uppercased()) \(printing.collectorNumber)")
                    .font(.caption)
                    .multilineTextAlignment(.center)
                    .padding(4)
            }
        }
        .aspectRatio(488 / 680, contentMode: .fit)
        .accessibilityHidden(true) // the text beside it says the same
        .task(id: printing.id) {
            image = nil
            guard let address = printing.images.first?.grid else { return }
            let loaded = await store?.image(at: address)
            if !Task.isCancelled { image = loaded }
        }
    }
}
