//
//  SidebarView.swift
//  FlashWhisper
//

import SwiftUI

struct SidebarView: View {
    let isMeetingRecording: Bool

    private static let width: CGFloat = 200

    @Environment(AppNavigation.self) private var navigation

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            header
                .padding(.horizontal, 8)
                .padding(.bottom, 16)

            ForEach(SidebarItem.primary) { item in
                row(for: item)
            }

            Spacer(minLength: 16)

            SidebarMenus()
                .padding(.bottom, 10)

            row(for: .whatsNew)
            row(for: .help)
            // Last, where it is in most apps. It opens a sheet, so it is
            // never the selected destination.
            SidebarRow(title: "Settings", symbolName: "gearshape", isPrimary: false, isSelected: false) {
                navigation.openSettings()
            }
            .help("Settings (⌘,)")
        }
        .padding(.horizontal, 8)
        .padding(.top, 56)
        .padding(.bottom, 16)
        .frame(width: Self.width)
        .frame(maxHeight: .infinity)
        .background(Color.sidebarBackground)
        .overlay(alignment: .trailing) {
            Rectangle().fill(.primary.opacity(0.08)).frame(width: 1)
        }
        // Slide the whole sidebar away without squeezing the labels or recreating the menus.
        .frame(width: navigation.isSidebarVisible ? Self.width : 0, alignment: .trailing)
        .clipped()
        .disabled(!navigation.isSidebarVisible)
        .accessibilityHidden(!navigation.isSidebarVisible)
    }

    private var header: some View {
        HStack(spacing: 6) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 24, height: 24)
                .accessibilityHidden(true)

            Text(verbatim: "FlashWhisper")
                .font(.system(size: 16, weight: .semibold))

            if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                Text(verbatim: version)
                    .font(.system(size: 11, weight: .medium))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .foregroundStyle(.secondary)
                    .background(.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                    .accessibilityLabel("Version \(version)")
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.85)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private func row(for item: SidebarItem) -> some View {
        SidebarRow(
            title: item.title,
            symbolName: item.symbolName,
            isPrimary: item.isPrimary,
            isSelected: navigation.selection == item,
            // Seen from any page: a recording goes on in the background.
            showsRecording: item == .meetings && isMeetingRecording
        ) {
            navigation.selection = item
        }
    }
}

struct SidebarToggle: View {
    let isMeetingRecording: Bool

    @Environment(AppNavigation.self) private var navigation
    @State private var isHovered = false

    var body: some View {
        let showsRecording = !navigation.isSidebarVisible && isMeetingRecording
        Button {
            navigation.isSidebarVisible.toggle()
        } label: {
            Image(systemName: "sidebar.left")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(isHovered ? .primary : .secondary)
                .frame(width: 30, height: 24)
                .background(.primary.opacity(isHovered ? 0.07 : 0), in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
                .overlay(alignment: .topTrailing) {
                    if showsRecording {
                        RecordingDot()
                    }
                }
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityLabel(navigation.sidebarToggleTitle)
        .accessibilityValue("Recording", isEnabled: showsRecording)
        .help("\(navigation.sidebarToggleTitle) (⌃⌘S)")
    }
}

private struct RecordingDot: View {
    var body: some View {
        Circle()
            .fill(.red)
            .frame(width: 7, height: 7)
            .accessibilityLabel("Recording")
    }
}

private struct SidebarRow: View {
    let title: LocalizedStringKey
    let symbolName: String
    /// The main destinations stand out a little from the utility rows.
    let isPrimary: Bool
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
                    .font(.system(size: 13, weight: isPrimary ? .medium : .regular))
                    .foregroundStyle(.primary.opacity(isSelected ? 1 : isPrimary ? 0.8 : 0.65))
                Spacer(minLength: 0)
                if showsRecording {
                    RecordingDot()
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, isPrimary ? 6 : 4)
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

    private var icon: some View {
        Image(systemName: symbolName)
            .font(.system(size: isPrimary ? 13 : 12, weight: .medium))
            .foregroundStyle(.primary.opacity(isSelected ? 1 : isPrimary ? 0.7 : 0.5))
            .frame(width: 20, height: 20)
    }
}

#Preview {
    SidebarView(isMeetingRecording: false)
        .environment(SpeechModelManager(engines: []))
        .environment(AppNavigation())
        .frame(height: 620)
}
