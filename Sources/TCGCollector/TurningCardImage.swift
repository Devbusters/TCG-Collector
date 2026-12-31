import CatalogueKit
import SwiftUI

/// A card's image. If the card has two sides, pointing at it shows a button that turns it over.
struct TurningCardImage: View {
    var printing: Printing
    var isLarge = false

    @State private var isTurned = false
    @State private var isPointedAt = false
    /// The back is only loaded once it may be needed.
    @State private var hasBack = false
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    var body: some View {
        if printing.images.count > 1 {
            CardImage(printing: printing, isLarge: isLarge)
                .hidden() // keeps the space, while the two sides turn in it
                .overlay {
                    Color.clear.modifier(Turn(angle: isTurned ? 180 : 0, front: side(0), back: hasBack ? side(1) : nil))
                }
                .overlay(alignment: .center) { button }
                .onHover { isInside in
                    isPointedAt = isInside
                    if isInside { hasBack = true }
                }
        } else {
            CardImage(printing: printing, isLarge: isLarge)
        }
    }

    private func side(_ face: Int) -> CardImage { CardImage(printing: printing, face: face, isLarge: isLarge) }

    /// In the middle, so it never covers the artist's name or the copyright line.
    private var button: some View {
        Label(isTurned ? "Show the front" : "Show the back", systemImage: "arrow.trianglehead.2.clockwise.rotate.90")
            .labelStyle(.iconOnly)
            .font(.title2.weight(.semibold))
            .foregroundStyle(.white)
            .frame(width: 44, height: 44)
            .background(.black.opacity(0.65), in: .circle)
            .overlay { Circle().strokeBorder(.white.opacity(0.7)) }
            .contentShape(.circle)
            // Neither a Button nor a tap, because the card waits for a double-click. Those would open
            // it on two quick clicks, or turn it only once a second click hasn't come.
            .highPriorityGesture(DragGesture(minimumDistance: 0).onEnded { drag in
                if CGRect(x: 0, y: 0, width: 44, height: 44).contains(drag.location) { turn() }
            })
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(.default, turn)
            .help(isTurned ? "Show the front" : "Show the back")
            .opacity(isPointedAt ? 1 : 0)
            .animation(.easeOut(duration: 0.15), value: isPointedAt)
            .allowsHitTesting(isPointedAt)
    }

    private func turn() {
        hasBack = true
        if reducesMotion { isTurned.toggle() } else {
            withAnimation(.easeInOut(duration: 0.5)) { isTurned.toggle() }
        }
    }
}

/// Shows whichever side faces the front while it turns.
private struct Turn: ViewModifier, Animatable {
    var angle: Double
    var front: CardImage
    var back: CardImage?

    nonisolated var animatableData: Double {
        get { angle }
        set { angle = newValue }
    }

    func body(content: Content) -> some View {
        content.overlay {
            ZStack {
                front.opacity(angle < 90 ? 1 : 0)
                // Turned round itself, so it isn't mirrored once the card is.
                back.rotation3DEffect(.degrees(180), axis: (0, 1, 0)).opacity(angle < 90 ? 0 : 1)
            }
            .rotation3DEffect(.degrees(angle), axis: (0, 1, 0), perspective: 0.5)
        }
    }
}
