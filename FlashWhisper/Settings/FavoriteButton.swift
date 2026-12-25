//
//  FavoriteButton.swift
//  FlashWhisper
//

import SwiftUI

/// A star that puts something among the favorites, or takes it out.
struct FavoriteButton: View {
    /// What is starred, for VoiceOver.
    let name: String
    @Binding var isFavorite: Bool

    var body: some View {
        Button {
            isFavorite.toggle()
        } label: {
            Image(systemName: isFavorite ? "star.fill" : "star")
                .foregroundStyle(isFavorite ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Favorite \(name)")
        .accessibilityValue(isFavorite ? Text("On") : Text("Off"))
        .accessibilityAddTraits(.isToggle)
        .help(isFavorite ? "Remove from Favorites" : "Add to Favorites")
    }
}

#Preview {
    HStack {
        FavoriteButton(name: "Large", isFavorite: .constant(false))
        FavoriteButton(name: "Large", isFavorite: .constant(true))
    }
    .padding()
}
