import SwiftUI

struct ContentView: View {
    var body: some View {
        ContentUnavailableView(
            "No cards yet",
            systemImage: "rectangle.stack",
            description: Text("Cataloguing isn't built yet.")
        )
        .frame(minWidth: 600, minHeight: 400)
    }
}
