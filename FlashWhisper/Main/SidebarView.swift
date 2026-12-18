//
//  SidebarView.swift
//  FlashWhisper
//

import SwiftUI

struct SidebarView: View {
    @Binding var selection: SidebarItem

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(SidebarItem.primary) { item in
                SidebarRow(item: item, isSelected: selection == item) { selection = item }
                    // Home sits apart from the feature destinations.
                    .padding(.bottom, item == .home ? 10 : 0)
            }

            Spacer(minLength: 16)

            ForEach(SidebarItem.secondary) { item in
                SidebarRow(item: item, isSelected: selection == item) { selection = item }
            }

            HStack(spacing: 5) {
                Image(systemName: "bolt.fill")
                Text(verbatim: "FlashWhisper")
            }
            .font(.callout.weight(.semibold))
            .foregroundStyle(.white.opacity(0.4))
            .frame(maxWidth: .infinity)
            .padding(.top, 18)
        }
        .padding(.horizontal, 10)
        // Clears the window's traffic-light buttons.
        .padding(.top, 52)
        .padding(.bottom, 16)
        .frame(width: 230)
        .frame(maxHeight: .infinity)
        .background(Color(red: 0.12, green: 0.12, blue: 0.12))
    }
}

private struct SidebarRow: View {
    let item: SidebarItem
    let isSelected: Bool
    var action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                icon
                Text(item.title)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.white.opacity(isSelected ? 1 : 0.8))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background(
                .white.opacity(isSelected ? 0.14 : isHovered ? 0.06 : 0),
                in: RoundedRectangle(cornerRadius: 12)
            )
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private var icon: some View {
        if item.isPrimary {
            Image(systemName: item.symbolName)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 26, height: 26)
                .background(item.tint.gradient, in: RoundedRectangle(cornerRadius: 7))
        } else {
            Image(systemName: item.symbolName)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.6))
                .frame(width: 26, height: 26)
                .background(.white.opacity(0.06), in: Circle())
                .overlay { Circle().strokeBorder(.white.opacity(0.1)) }
        }
    }
}

#Preview {
    @Previewable @State var selection: SidebarItem = .home
    SidebarView(selection: $selection)
        .frame(height: 620)
        .preferredColorScheme(.dark)
}
