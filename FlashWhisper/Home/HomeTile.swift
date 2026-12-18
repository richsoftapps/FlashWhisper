//
//  HomeTile.swift
//  FlashWhisper
//

import SwiftUI

/// One of the actions at the top of Home: an icon, what it does, how to start
/// it, and on the trailing edge its shortcut or its progress.
struct HomeTile<Accessory: View>: View {
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey
    let symbolName: String
    var tint: Color = .blue
    var action: () -> Void
    @ViewBuilder var accessory: Accessory

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbolName)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(tint.gradient, in: RoundedRectangle(cornerRadius: 9))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.callout.weight(.semibold))
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                Spacer(minLength: 8)
                accessory
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .background(.primary.opacity(isHovered ? 0.09 : 0.05), in: RoundedRectangle(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14).strokeBorder(.primary.opacity(0.08))
        }
        .onHover { isHovered = $0 }
    }
}

/// A key or shortcut drawn as a keyboard key, such as "fn" or "⌘O".
struct Keycap: View {
    let label: String

    var body: some View {
        Text(verbatim: label)
            .font(.system(size: 11, weight: .semibold, design: .rounded))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 7)
            .frame(minWidth: 26, minHeight: 22)
            .background(.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
            .overlay {
                RoundedRectangle(cornerRadius: 6).strokeBorder(.primary.opacity(0.12))
            }
    }
}
