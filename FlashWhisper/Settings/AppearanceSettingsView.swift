//
//  AppearanceSettingsView.swift
//  FlashWhisper
//

import SwiftUI

struct AppearanceSettingsView: View {
    @AppStorage(SettingsKey.theme) private var theme: AppTheme = .auto
    @AppStorage(SettingsKey.recordingWindowStyle) private var recordingWindowStyle: RecordingWindowStyle = .classic

    var body: some View {
        VStack(spacing: 0) {
            SettingsRow(title: "Theme") {
                ForEach(AppTheme.allCases) { option in
                    OptionTile(title: option.title, isSelected: theme == option) {
                        theme = option
                    } thumbnail: {
                        ThemeThumbnail(theme: option)
                    }
                }
            }

            Divider().padding(.horizontal, 16)

            SettingsRow(title: "Recording window") {
                ForEach(RecordingWindowStyle.allCases) { option in
                    OptionTile(title: option.title, isSelected: recordingWindowStyle == option) {
                        recordingWindowStyle = option
                    } thumbnail: {
                        RecordingWindowThumbnail(style: option)
                    }
                }
            }
        }
        .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14).strokeBorder(.primary.opacity(0.08))
        }
    }
}

/// A label on the left and its options on the right.
private struct SettingsRow<Options: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder var options: Options

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(title)
                .font(.callout.weight(.medium))
                .padding(.top, 4)
            Spacer(minLength: 12)
            options
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

/// A picture with a caption that works like a radio button.
private struct OptionTile<Thumbnail: View>: View {
    let title: LocalizedStringKey
    let isSelected: Bool
    var action: () -> Void
    @ViewBuilder var thumbnail: Thumbnail

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                thumbnail
                    .frame(width: 100, height: 48)
                    .clipShape(RoundedRectangle(cornerRadius: 7))
                    .overlay {
                        RoundedRectangle(cornerRadius: 7).strokeBorder(.primary.opacity(0.12))
                    }
                    .padding(3)
                    .overlay {
                        RoundedRectangle(cornerRadius: 10)
                            .strokeBorder(Color.accentColor, lineWidth: 2)
                            .opacity(isSelected ? 1 : 0)
                    }
                Text(title)
                    .font(.caption.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? .primary : .secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// A tiny desktop with a window on it, in the theme's colors.
private struct ThemeThumbnail: View {
    let theme: AppTheme

    var body: some View {
        switch theme {
        case .light:
            desktop(isDark: false)
        case .dark:
            desktop(isDark: true)
        case .auto:
            HStack(spacing: 0) {
                desktop(isDark: true)
                desktop(isDark: false)
            }
        }
    }

    private func desktop(isDark: Bool) -> some View {
        ZStack(alignment: .bottomLeading) {
            LinearGradient(
                colors: isDark
                    ? [Color(red: 0.10, green: 0.12, blue: 0.40), Color(red: 0.22, green: 0.30, blue: 0.75)]
                    : [Color(red: 0.80, green: 0.84, blue: 0.78), Color(red: 0.30, green: 0.50, blue: 0.85)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            HStack(spacing: 3) {
                ForEach([Color.red, .yellow, .green], id: \.self) { color in
                    Circle().fill(color).frame(width: 5, height: 5)
                }
                Spacer(minLength: 0)
            }
            .padding(5)
            .frame(maxWidth: .infinity)
            .frame(height: 22, alignment: .top)
            .background(
                isDark ? Color(white: 0.12) : Color(white: 0.96),
                in: UnevenRoundedRectangle(topLeadingRadius: 5, topTrailingRadius: 5)
            )
            .padding(.horizontal, 8)
        }
    }
}

private struct RecordingWindowThumbnail: View {
    let style: RecordingWindowStyle

    var body: some View {
        ZStack {
            Color.primary.opacity(0.06)
            switch style {
            case .classic:
                waveform
                    .frame(width: 66, height: 30)
                    .background(.black, in: RoundedRectangle(cornerRadius: 6))
            case .mini:
                waveform
                    .frame(width: 50, height: 20)
                    .background(.black, in: Capsule())
            case .none:
                Image(systemName: "eye.slash")
                    .font(.system(size: 14))
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private var waveform: some View {
        Image(systemName: "waveform")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.white)
    }
}

#Preview {
    AppearanceSettingsView()
        .padding()
        .frame(width: 620)
}
