//
//  SettingsComponents.swift
//  FlashWhisper
//

import SwiftUI

/// Related settings in one card, with an optional heading above it and a
/// note below. Every pane is built from these, so that they all look alike.
struct SettingsSection<Content: View>: View {
    var title: LocalizedStringKey?
    var footer: LocalizedStringKey?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 4)
                    .accessibilityAddTraits(.isHeader)
            }
            VStack(spacing: 0) {
                // A line between each two rows, whichever of them show.
                Group(subviews: content) { rows in
                    ForEach(rows) { row in
                        if row.id != rows.first?.id {
                            Divider().padding(.horizontal, 16)
                        }
                        row
                    }
                }
            }
            .cardBackground()
            if let footer {
                Text(footer)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
        }
    }
}

/// A title on the left, and its control on the right. What needs explaining
/// goes behind an ⓘ; what has to be known before choosing, under the title.
struct SettingsRow<Control: View>: View {
    let title: LocalizedStringKey
    var detail: LocalizedStringKey?
    var help: LocalizedStringKey?
    /// Something that went wrong with the setting.
    var error: String?
    @ViewBuilder var control: Control

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.callout.weight(.medium))
                    if let help {
                        InfoButton(text: help)
                    }
                }
                if let detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let error {
                    Text(verbatim: error)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            control
        }
        .settingsRowPadding()
    }
}

/// A `SettingsRow` with a switch.
struct SettingsToggle: View {
    let title: LocalizedStringKey
    var detail: LocalizedStringKey?
    var help: LocalizedStringKey?
    var error: String?
    @Binding var isOn: Bool

    var body: some View {
        SettingsRow(title: title, detail: detail, help: help, error: error) {
            Toggle(title, isOn: $isOn)
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
        }
    }
}

/// A small ⓘ that explains a setting in a popover.
struct InfoButton: View {
    let text: LocalizedStringKey
    @State private var isShown = false

    var body: some View {
        Button {
            isShown = true
        } label: {
            Image(systemName: "info.circle")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("About this setting")
        .appPopover(isPresented: $isShown) {
            Text(text)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
                .padding(14)
                .frame(width: 300)
        }
    }
}

extension View {
    /// The size of a row in a `SettingsSection`.
    func settingsRowPadding() -> some View {
        frame(minHeight: 24)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
    }
}

/// Space between the sections of a pane.
let settingsSectionSpacing: CGFloat = 22
