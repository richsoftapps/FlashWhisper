//
//  SettingsView.swift
//  FlashWhisper
//

import SwiftUI

/// Settings sheet: its own sidebar on the left, the selected pane on the right.
struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var pane: SettingsPane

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
                    SettingsSidebarRow(pane: item, isSelected: pane == item) { pane = item }
                }
                Spacer().frame(height: 12)
            }

            Button {
                pane = .advanced
            } label: {
                HStack(spacing: 4) {
                    Text(SettingsPane.advanced.title)
                    Image(systemName: "chevron.right").font(.caption2.weight(.semibold))
                }
                .font(.callout.weight(.medium))
                .foregroundStyle(.primary.opacity(pane == .advanced ? 0.95 : 0.55))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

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
                        SpeakerIdentificationSetting()
                    case .appearance:
                        AppearanceSettingsView()
                    case .sound:
                        SoundSettingsView()
                    case .shortcuts:
                        ShortcutsSettingsView()
                    case .models:
                        ModelsSettingsView()
                    default:
                        placeholder
                    }
                }
                .padding(.horizontal, 28)
                .padding(.bottom, 24)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Placeholder until each pane gets its own controls.
    private var placeholder: some View {
        VStack(spacing: 10) {
            Image(systemName: pane.symbolName)
                .font(.system(size: 30))
                .foregroundStyle(.tertiary)
            Text(pane.title)
                .font(.title3.weight(.semibold))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 180)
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
