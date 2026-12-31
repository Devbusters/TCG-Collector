import SwiftUI

/// How big cards are in the grids. All of them share one size.
enum CardSize {
    static let usual = 150.0
    static let range = 110.0...450.0
    static let step = 40.0
    static let spacing = 12.0

    /// The usual image is 488 pixels wide, which starts to blur on a Retina display above this.
    static func needsLargeImages(_ width: Double) -> Bool { width > 240 }

    /// How many columns fit in a grid this wide, with space around it.
    static func count(_ width: Double, in available: Double) -> Int {
        max(1, Int((available - spacing) / (width + spacing)))
    }

    /// Cards grow to fill the row, but not so much that one column fills the window.
    static func columns(_ width: Double, count: Int) -> [GridItem] {
        Array(repeating: GridItem(.flexible(maximum: width * 1.5), spacing: spacing, alignment: .top),
              count: count)
    }

    static func columns(_ width: Double) -> [GridItem] {
        [GridItem(.adaptive(minimum: width, maximum: width * 1.5), spacing: spacing, alignment: .top)]
    }
}

struct CardSizeSlider: View {
    @Bindable var session: CollectionSession

    var body: some View {
        Slider(value: $session.cardWidth, in: CardSize.range) {
            Text("Card size")
        } minimumValueLabel: {
            Image(systemName: "photo").imageScale(.small)
        } maximumValueLabel: {
            Image(systemName: "photo").imageScale(.large)
        }
        .labelsHidden()
        .controlSize(.small)
        .frame(width: 150)
        .foregroundStyle(.secondary)
        .help("Card size (⌘+ and ⌘-)")
    }
}

extension View {
    /// Keeps the same cards in view in a scroll view when their size changes.
    /// - Parameter ids: of every card in the grid, in order.
    func keepsPlace<ID: Hashable & Sendable>(among ids: @escaping () -> [ID], cardWidth: Double) -> some View {
        modifier(PlaceKeeper(ids: ids, cardWidth: cardWidth))
    }
}

private struct PlaceKeeper<ID: Hashable & Sendable>: ViewModifier {
    var ids: () -> [ID]
    var cardWidth: Double
    @State private var place = Place()

    /// Not observed, because it changes with every bit of scrolling.
    @MainActor private final class Place {
        /// How far down the grid is, from 0 to 1.
        var fraction = 0.0
        /// The card width that was measured at. Nil until the first measurement.
        var width: Double?
    }

    private struct Reading: Equatable {
        var fraction: Double
        var width: Double
    }

    func body(content: Content) -> some View {
        ScrollViewReader { scroll in
            content
                .onScrollGeometryChange(for: Reading.self) { [cardWidth] geometry in
                    let height = geometry.contentSize.height
                    return Reading(
                        fraction: height > 0 ? max(0, geometry.visibleRect.minY / height) : 0,
                        width: cardWidth)
                } action: { _, reading in
                    // While resizing, the place to return to is where it was before.
                    guard place.width == nil || place.width == reading.width else { return }
                    place.width = reading.width
                    place.fraction = reading.fraction
                }
                .onChange(of: cardWidth) { restore(scroll) }
                .task(id: cardWidth) {
                    guard place.width != nil, place.width != cardWidth else { return }
                    // The first try can land a little off, until the new rows have been laid out.
                    for _ in 0..<2 {
                        try? await Task.sleep(for: .milliseconds(150))
                        if Task.isCancelled { return }
                        restore(scroll)
                    }
                    place.width = cardWidth
                }
        }
    }

    private func restore(_ scroll: ScrollViewProxy) {
        let ids = ids()
        // Rows are equally tall, so this far down the grid is also this far through the cards.
        let index = Int((place.fraction * Double(ids.count)).rounded())
        // At the top there's nothing to restore, and scrolling would hide the space above.
        guard index > 0, let id = ids.indices.contains(index) ? ids[index] : ids.last else { return }
        scroll.scrollTo(id, anchor: .top)
    }
}
