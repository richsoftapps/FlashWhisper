//
//  SearchField.swift
//  FlashWhisper
//

import SwiftUI

/// The search field at the top of a page. ⌘F puts the cursor in it, and esc
/// empties it.
struct SearchField: View {
    /// Also that of the buttons next to it. As in Mail's toolbar.
    static let height: CGFloat = 36

    let prompt: LocalizedStringKey
    @Binding var text: String
    /// For a field that is only there while searching: called on esc. It gets
    /// the cursor as it appears.
    var onClose: (() -> Void)?

    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .focused($isFocused)
                .onExitCommand {
                    text = ""
                    isFocused = false
                    onClose?()
                }
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear")
            }
        }
        .font(.body)
        .padding(.horizontal, 12)
        .frame(width: 220, height: Self.height)
        .barSurface()
        .overlay {
            Capsule().strokeBorder(Color.accentColor.opacity(isFocused ? 0.6 : 0), lineWidth: 2)
        }
        .help("Search (⌘F). Press esc to clear.")
        // The first field of a page would get the cursor by itself.
        .onAppear {
            DispatchQueue.main.async { isFocused = onClose != nil }
        }
        .background {
            // Not seen: gives the page ⌘F.
            Button("Find") { isFocused = true }
                .keyboardShortcut("f", modifiers: .command)
                .opacity(0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}
