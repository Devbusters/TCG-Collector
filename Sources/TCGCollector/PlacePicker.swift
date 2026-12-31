import SwiftUI

/// Chooses the binder or box cards are kept in, or makes a new one.
struct PlacePicker: View {
    var title = "Place"
    var places: [String]
    /// Empty is no place. Nil is different places.
    var selection: String?
    var choose: (String) -> Void
    @State private var isNaming = false

    private enum Choice: Hashable { case none, place(String), new, mixed }

    var body: some View {
        Picker(title, selection: Binding {
            selection.map { $0.isEmpty ? .none : .place($0) } ?? Choice.mixed
        } set: { choice in
            switch choice {
            case .none: choose("")
            case .place(let place): choose(place)
            case .new: isNaming = true
            case .mixed: break
            }
        }) {
            if selection == nil { Text("Mixed").tag(Choice.mixed) }
            Text("No place").tag(Choice.none)
            ForEach(options, id: \.self) { Text($0).tag(Choice.place($0)) }
            Divider()
            Text("New Place…").tag(Choice.new)
        }
        .popover(isPresented: $isNaming) {
            PlaceName(title: "Name of the binder or box", button: "Use") { name in
                // Typing one that's there already means that one.
                choose(places.first { $0.localizedCaseInsensitiveCompare(name) == .orderedSame } ?? name)
                isNaming = false
            }
        }
    }

    /// A new place has no cards yet, so it isn't among the others.
    private var options: [String] {
        guard let selection, !selection.isEmpty, !places.contains(selection) else { return places }
        return places + [selection]
    }
}

/// Asks for the name of a place.
struct PlaceName: View {
    var title: String
    var button: String
    var save: (String) -> Void
    @State private var name: String

    init(title: String, name: String = "", button: String, save: @escaping (String) -> Void) {
        self.title = title
        self.button = button
        self.save = save
        _name = State(initialValue: name)
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading) {
            Text(title)
            HStack {
                ClearableField("Blue binder", text: $name, startsFocused: true).onSubmit(submit)
                Button(button, action: submit).disabled(trimmed.isEmpty)
            }
        }
        .padding()
        .frame(width: 300)
    }

    private func submit() { if !trimmed.isEmpty { save(trimmed) } }
}
