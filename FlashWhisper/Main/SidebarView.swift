//
//  SidebarView.swift
//  FlashWhisper
//

import SwiftUI

struct SidebarView: View {
    @Environment(AppNavigation.self) private var navigation
    @Environment(SpeechModelManager.self) private var speechModels

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(SidebarItem.primary) { item in
                row(for: item)
                    // Home sits apart from the feature destinations.
                    .padding(.bottom, item == .home ? 8 : 0)
            }

            Spacer(minLength: 16)

            CurrentModelRow(model: speechModels.selectedModel, loadState: speechModels.loadState) {
                navigation.openSettings(.models)
            }
                .padding(.bottom, 6)

            row(for: .help)
            // Settings opens a sheet; it is never the selected destination.
            SidebarRow(title: "Settings", symbolName: "gearshape", tint: nil, isSelected: false) {
                navigation.openSettings()
            }
            .help("Settings (⌘,)")
            row(for: .whatsNew)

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
        .frame(width: 186)
        .frame(maxHeight: .infinity)
        .background(Color.sidebarBackground)
    }

    private func row(for item: SidebarItem) -> some View {
        SidebarRow(
            title: item.title,
            symbolName: item.symbolName,
            tint: item.isPrimary ? item.tint : nil,
            isSelected: navigation.selection == item
        ) {
            navigation.selection = item
        }
    }
}

/// Shows which speech model transcribes, and opens the model list.
private struct CurrentModelRow: View {
    let model: SpeechModel?
    let loadState: SpeechModelManager.LoadState
    var action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Group {
                    if model != nil, loadState == .loading {
                        ProgressView().controlSize(.mini)
                    } else if let model, !hasProblem {
                        EngineIcon(engineID: model.engineID, size: 16)
                    } else {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.orange)
                    }
                }
                .frame(width: 20, height: 20)
                VStack(alignment: .leading, spacing: 0) {
                    caption
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    if let model {
                        Text(verbatim: model.name)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.primary.opacity(0.85))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    } else {
                        Text("No model selected")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.primary.opacity(0.85))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(.primary.opacity(isHovered ? 0.09 : 0.05), in: RoundedRectangle(cornerRadius: 9))
            .overlay {
                RoundedRectangle(cornerRadius: 9).strokeBorder(.primary.opacity(0.07))
            }
            .contentShape(RoundedRectangle(cornerRadius: 9))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help("Choose the transcription model")
    }

    private var hasProblem: Bool {
        if model == nil { return true }
        if case .failed = loadState { return true }
        return false
    }

    private var caption: Text {
        guard model != nil else { return Text("Model") }
        return switch loadState {
        case .loading: Text("Loading model…")
        case .loaded: Text("Model ready")
        case .failed: Text("Model failed to load")
        case .unloaded: Text("Model")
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
    var action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                icon
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.primary.opacity(isSelected ? 1 : 0.8))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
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
            Image(systemName: symbolName)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.primary.opacity(0.6))
                .frame(width: 20, height: 20)
                .background(.primary.opacity(0.06), in: Circle())
                .overlay { Circle().strokeBorder(.primary.opacity(0.1)) }
        }
    }
}

#Preview {
    SidebarView()
        .environment(SpeechModelManager(engines: []))
        .environment(AppNavigation())
        .frame(height: 620)
}
