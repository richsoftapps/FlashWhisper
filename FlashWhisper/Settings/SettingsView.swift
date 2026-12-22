//
//  SettingsView.swift
//  FlashWhisper
//

import SwiftUI

/// Settings sheet: its own sidebar on the left, the selected pane on the right.
struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var pane: SettingsPane
    /// Whether the Models pane has opened its licenses page.
    @State private var showsModelLicenses = false

    init(initialPane: SettingsPane = .appearance) {
        _pane = State(initialValue: initialPane)
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            content
        }
        .frame(width: 840, height: 620)
        .background(Color.sidebarBackground)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Settings")
                .font(.headline)
                .padding(.leading, 8)
                .padding(.bottom, 10)

            ForEach(SettingsPane.groups, id: \.self) { group in
                ForEach(group) { item in
                    SettingsSidebarRow(pane: item, isSelected: pane == item) {
                        pane = item
                        showsModelLicenses = false
                    }
                }
                Spacer().frame(height: 12)
            }

            Spacer(minLength: 12)

            SettingsFooterRow(symbolName: "exclamationmark.bubble.fill", title: "Report issue")
            SettingsFooterRow(symbolName: "arrow.down.circle", title: "Check updates", detail: versionText)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 16)
        .frame(width: 216)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var content: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel("Close")
            }
            .padding(.top, 8)
            .padding(.trailing, 10)

            ScrollView {
                Group {
                    switch pane {
                    case .dictation:
                        DictationSettingsView { pane = .models }
                    case .meetings:
                        MeetingsSettingsView()
                    case .appearance:
                        AppearanceSettingsView()
                    case .sound:
                        SoundSettingsView()
                    case .shortcuts:
                        ShortcutsSettingsView()
                    case .application:
                        ApplicationSettingsView()
                    case .permissions:
                        PermissionsSettingsView()
                    case .models:
                        if showsModelLicenses {
                            ModelLicensesView { showsModelLicenses = false }
                        } else {
                            ModelsSettingsView { showsModelLicenses = true }
                        }
                    }
                }
                .padding(.horizontal, 28)
                .padding(.bottom, 24)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var versionText: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        return String(localized: "Version \(version)")
    }
}

private struct SettingsSidebarRow: View {
    let pane: SettingsPane
    let isSelected: Bool
    var action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: pane.symbolName)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.primary.opacity(0.85))
                    .frame(width: 20, height: 20)
                    .background(.primary.opacity(0.12), in: RoundedRectangle(cornerRadius: 5))
                Text(pane.title)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.primary.opacity(isSelected ? 1 : 0.8))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                .primary.opacity(isSelected ? 0.12 : isHovered ? 0.05 : 0),
                in: RoundedRectangle(cornerRadius: 8)
            )
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Bottom-of-sidebar entries. They have no action yet.
private struct SettingsFooterRow: View {
    let symbolName: String
    let title: LocalizedStringKey
    var detail: String?

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbolName)
                .font(.system(size: 13))
                .frame(width: 20, height: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.callout.weight(.medium))
                if let detail {
                    Text(detail).font(.caption).opacity(0.7)
                }
            }
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
    }
}

#Preview {
    SettingsView()
}
