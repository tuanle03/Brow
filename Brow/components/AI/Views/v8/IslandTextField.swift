import SwiftUI

/// A one-line field in the panel. While it holds text the panel stays open when
/// the pointer leaves, so that a half-written answer is not lost.
struct IslandTextField: View {
    var placeholder: LocalizedStringKey
    @Binding var text: String
    var model: AIAppModel = .shared
    var onSubmit: () -> Void = {}

    var body: some View {
        TextField(placeholder, text: $text)
            .textFieldStyle(.plain)
            .font(.system(size: 12))
            .foregroundStyle(V6Palette.paper)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(V6Palette.paper.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .onSubmit(onSubmit)
            .onExitCommand { text = "" }
            .onChange(of: text) { model.isDrafting = !text.isEmpty }
            .onDisappear { model.isDrafting = false }
    }
}
