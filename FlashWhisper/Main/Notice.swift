//
//  Notice.swift
//  FlashWhisper
//

import SwiftUI

/// A tinted line in the main window for something that needs the user's
/// attention, with the button that deals with it on the trailing edge.
struct Notice<Action: View>: View {
    let text: LocalizedStringKey
    let symbolName: String
    let tint: Color
    /// Puts the notice away. `nil` for one that stays until it is dealt with.
    var onDismiss: (() -> Void)?
    @ViewBuilder var action: Action

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbolName).foregroundStyle(tint)
            Text(text)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            action
            if let onDismiss {
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Dismiss")
                .accessibilityLabel("Dismiss")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(tint.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
    }
}

extension Notice where Action == EmptyView {
    init(text: LocalizedStringKey, symbolName: String, tint: Color, onDismiss: (() -> Void)? = nil) {
        self.init(text: text, symbolName: symbolName, tint: tint, onDismiss: onDismiss) { EmptyView() }
    }
}
