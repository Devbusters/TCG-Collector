import SwiftUI

/// A text box with an ✕ that empties it.
struct ClearableField: View {
    var prompt: String
    @Binding var text: String
    var axis = Axis.horizontal
    /// Whether to start typing here as soon as it appears.
    var startsFocused = false
    /// For text that's only saved at the end, so emptying it saves too.
    var onClear: () -> Void = {}
    @FocusState private var isFocused: Bool

    init(
        _ prompt: String, text: Binding<String>, axis: Axis = .horizontal,
        startsFocused: Bool = false, onClear: @escaping () -> Void = {}
    ) {
        self.prompt = prompt
        _text = text
        self.axis = axis
        self.startsFocused = startsFocused
        self.onClear = onClear
    }

    var body: some View {
        HStack(alignment: axis == .vertical ? .top : .center, spacing: 4) {
            TextField("", text: $text, axis: axis)
                .accessibilityLabel(prompt)
                .textFieldStyle(.plain)
                .focused($isFocused)
                .background(alignment: axis == .vertical ? .topLeading : .leading) {
                    // The field's own prompt can be as dark as something typed.
                    if text.isEmpty {
                        Text(prompt).foregroundStyle(.secondary).lineLimit(1).accessibilityHidden(true)
                    }
                }
            if !text.isEmpty {
                ClearButton {
                    text = ""
                    onClear()
                    isFocused = true
                }
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background(Color(nsColor: .textBackgroundColor), in: .rect(cornerRadius: 6))
        .overlay {
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(isFocused ? AnyShapeStyle(.tint) : AnyShapeStyle(.separator),
                              lineWidth: isFocused ? 2 : 1)
                .allowsHitTesting(false)
        }
        .contentShape(.rect)
        .onTapGesture { isFocused = true }
        .onAppear { if startsFocused { isFocused = true } }
    }
}

struct ClearButton: View {
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Label("Clear", systemImage: "xmark.circle.fill").labelStyle(.iconOnly)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .help("Clear")
    }
}
