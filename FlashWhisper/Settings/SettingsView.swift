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

    init(initialPane: SettingsPane = .models) {
        _pane = State(initialValue: initialPane)
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            content
        }
        .frame(width: 760, height: 600)
        .background(Color.sidebarBackground)
        .onChange(of: pane, initial: true) { _, pane in
            UserDefaults.standard.set(pane.rawValue, forKey: SettingsKey.lastSettingsPane)
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Settings")
                .font(.system(size: 13, weight: .semibold))
                .padding(.leading, 6)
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

            Text(verbatim: versionText)
                .font(.caption)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .padding(.horizontal, 8)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 16)
        .frame(width: 196)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var content: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                if isShowingLicenses {
                    Button {
                        showsModelLicenses = false
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 24, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Back to Models")
                    .help("Back to Models")
                }
                // The sidebar shows which pane this is.
                if isShowingLicenses {
                    Text("Model Licenses")
                        .font(.system(size: 13, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                }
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
            .padding(.leading, 24)
            .padding(.trailing, 10)
            .padding(.top, 10)
            .padding(.bottom, 6)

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
                    case .storage:
                        StorageSettingsView()
                    case .application:
                        ApplicationSettingsView()
                    case .permissions:
                        PermissionsSettingsView()
                    case .models:
                        if showsModelLicenses {
                            ModelLicensesView()
                        } else {
                            ModelsSettingsView { showsModelLicenses = true }
                        }
                    }
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
            }
            // Each page starts at its top, wherever the last was scrolled to.
            .id(isShowingLicenses ? "licenses" : pane.rawValue)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var isShowingLicenses: Bool { pane == .models && showsModelLicenses }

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

#Preview {
    SettingsView()
}
