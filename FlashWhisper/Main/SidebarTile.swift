//
//  SidebarTile.swift
//  FlashWhisper
//

import SwiftUI

/// One of the actions at the top of the sidebar, within reach on every page:
/// an icon, what it does, and on the trailing edge its shortcut or its progress.
struct SidebarTile<Accessory: View>: View {
    let title: LocalizedStringKey
    /// What is happening, while something is.
    var subtitle: LocalizedStringKey?
    let symbolName: String
    var tint: Color = .blue
    var action: () -> Void
    @ViewBuilder var accessory: Accessory

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbolName)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 26, height: 26)
                    .background(tint.gradient, in: RoundedRectangle(cornerRadius: 7))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.callout.weight(.semibold))
                    if let subtitle {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .lineLimit(1)
                .layoutPriority(1)
                Spacer(minLength: 0)
                // A long shortcut gives way to the title.
                ViewThatFits(in: .horizontal) {
                    accessory
                    Color.clear.frame(width: 0, height: 0)
                }
            }
            .padding(.horizontal, 8)
            // One height, with or without a subtitle.
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .background(.primary.opacity(isHovered ? 0.09 : 0.05), in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(0.08))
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
