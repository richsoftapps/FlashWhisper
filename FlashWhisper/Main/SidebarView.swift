//
//  SidebarView.swift
//  FlashWhisper
//

import SwiftUI

struct SidebarView: View {
    @Environment(AppNavigation.self) private var navigation
    @Environment(MeetingController.self) private var meetings

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            VStack(spacing: 6) {
                DictateTile()
                SidebarTile(title: "Import Files", symbolName: "square.and.arrow.down.fill") {
                    navigation.importFiles()
                } accessory: {
                    Keycap(label: "⌘O")
                }
                .help("Choose audio or video files, or drop them anywhere in the window")
            }
            .padding(.bottom, 12)

            ForEach(SidebarItem.primary) { item in
                row(for: item)
            }

            Spacer(minLength: 16)

            row(for: .whatsNew)
            row(for: .help)
            // Last, where it is in most apps. It opens a sheet, so it is
            // never the selected destination.
            SidebarRow(title: "Settings", symbolName: "gearshape", tint: nil, isSelected: false) {
                navigation.openSettings()
            }
            .help("Settings (⌘,)")

            HStack(spacing: 5) {
                Image(systemName: "bolt.fill")
                Text(verbatim: "FlashWhisper")
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.primary.opacity(0.4))
            .frame(maxWidth: .infinity)
            .padding(.top, 14)
        }
        .padding(.horizontal, 8)
        // Clears the window's traffic-light buttons.
        .padding(.top, 42)
        .padding(.bottom, 12)
        .frame(width: 200)
        .frame(maxHeight: .infinity)
        .background(Color.sidebarBackground)
    }

    private func row(for item: SidebarItem) -> some View {
        SidebarRow(
            title: item.title,
            symbolName: item.symbolName,
            tint: item.isPrimary ? item.tint : nil,
            isSelected: navigation.selection == item,
            // Seen from any page: a recording goes on in the background.
            showsRecording: item == .meetings && meetings.isRecording
        ) {
            navigation.selection = item
        }
    }
}

private struct SidebarRow: View {
    let title: LocalizedStringKey
    let symbolName: String
    /// Color of the icon plate, or `nil` for the plain round icon of the
    /// utility rows.
    let tint: Color?
    let isSelected: Bool
    /// Marks the row with a red dot.
    var showsRecording = false
    var action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                icon
                Text(title)
                    .font(.system(size: 13, weight: tint == nil ? .regular : .medium))
                    .foregroundStyle(.primary.opacity(isSelected ? 1 : tint == nil ? 0.65 : 0.8))
                Spacer(minLength: 0)
                if showsRecording {
                    Circle()
                        .fill(.red)
                        .frame(width: 7, height: 7)
                        .accessibilityLabel("Recording")
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, tint == nil ? 4 : 6)
            .background(
                .primary.opacity(isSelected ? 0.12 : isHovered ? 0.06 : 0),
                in: RoundedRectangle(cornerRadius: 9)
            )
            .contentShape(RoundedRectangle(cornerRadius: 9))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private var icon: some View {
        if let tint {
            Image(systemName: symbolName)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(tint.gradient, in: RoundedRectangle(cornerRadius: 5.5))
        } else {
            // No plate: the utility rows stay quieter than the destinations.
            Image(systemName: symbolName)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.primary.opacity(isSelected ? 0.8 : 0.5))
                .frame(width: 20, height: 20)
        }
    }
}

#Preview {
    SidebarView()
        .environment(AppNavigation())
        .frame(height: 620)
}
