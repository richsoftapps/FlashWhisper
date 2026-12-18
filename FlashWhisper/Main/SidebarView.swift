//
//  SidebarView.swift
//  FlashWhisper
//

import SwiftUI

struct SidebarView: View {
    @Binding var selection: SidebarItem
    /// Settings opens as a sheet instead of becoming the selected destination.
    var onOpenSettings: (SettingsPane) -> Void

    @Environment(SpeechModelManager.self) private var speechModels

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(SidebarItem.primary) { item in
                SidebarRow(item: item, isSelected: selection == item) { selection = item }
                    // Home sits apart from the feature destinations.
                    .padding(.bottom, item == .home ? 10 : 0)
            }

            Spacer(minLength: 16)

            CurrentModelRow(model: speechModels.selectedModel) { onOpenSettings(.models) }
                .padding(.bottom, 8)

            ForEach(SidebarItem.secondary) { item in
                SidebarRow(item: item, isSelected: selection == item) {
                    if item == .settings {
                        onOpenSettings(.appearance)
                    } else {
                        selection = item
                    }
                }
            }

            HStack(spacing: 5) {
                Image(systemName: "bolt.fill")
                Text(verbatim: "FlashWhisper")
            }
            .font(.callout.weight(.semibold))
            .foregroundStyle(.primary.opacity(0.4))
            .frame(maxWidth: .infinity)
            .padding(.top, 18)
        }
        .padding(.horizontal, 10)
        // Clears the window's traffic-light buttons.
        .padding(.top, 52)
        .padding(.bottom, 16)
        .frame(width: 230)
        .frame(maxHeight: .infinity)
        .background(Color.sidebarBackground)
    }
}

/// Shows which speech model transcribes, and opens the model list.
private struct CurrentModelRow: View {
    let model: SpeechModel?
    var action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: model == nil ? "exclamationmark.triangle.fill" : "cpu")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(model == nil ? AnyShapeStyle(.orange) : AnyShapeStyle(.primary.opacity(0.6)))
                    .frame(width: 26, height: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Model")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    if let model {
                        Text(verbatim: model.name)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.primary.opacity(0.85))
                            .lineLimit(1)
                    } else {
                        Text("No model selected")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.primary.opacity(0.85))
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(.primary.opacity(isHovered ? 0.09 : 0.05), in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.07))
            }
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help("Choose the transcription model")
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
                    .foregroundStyle(.primary.opacity(isSelected ? 1 : 0.8))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background(
                .primary.opacity(isSelected ? 0.12 : isHovered ? 0.06 : 0),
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
                .foregroundStyle(.primary.opacity(0.6))
                .frame(width: 26, height: 26)
                .background(.primary.opacity(0.06), in: Circle())
                .overlay { Circle().strokeBorder(.primary.opacity(0.1)) }
        }
    }
}

#Preview {
    @Previewable @State var selection: SidebarItem = .home
    SidebarView(selection: $selection, onOpenSettings: { _ in })
        .environment(SpeechModelManager(engines: []))
        .frame(height: 620)
}
