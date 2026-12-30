import CatalogueKit
import SwiftUI

/// One face of a card, or its name, set and number when there's no image to show.
/// Scryfall doesn't allow cropping, covering or stretching card images.
struct CardImage: View {
    var printing: Printing
    var face = 0
    /// Large images take longer, so the small one shows first.
    var isLarge = false

    @Environment(\.imageStore) private var store
    @State private var image: NSImage?

    private struct Request: Equatable {
        var id: String
        var face: Int
    }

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
        .task(id: Request(id: printing.id, face: face)) {
            image = nil
            guard printing.images.indices.contains(face) else { return }
            let addresses = printing.images[face]
            for address in isLarge ? [addresses.grid, addresses.display] : [addresses.grid] {
                let loaded = await store?.image(at: address)
                if Task.isCancelled { return }
                // Offline, the small image stays if the large one was never downloaded.
                if let loaded { image = loaded }
            }
        }
    }
}
