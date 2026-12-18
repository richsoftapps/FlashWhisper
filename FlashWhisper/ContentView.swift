//
//  ContentView.swift
//  FlashWhisper
//
//  Created by Inyoung on 12/18/26.
//

import SwiftData
import SwiftUI

/// Main window: sidebar menu on the left, the selected destination on the right.
struct ContentView: View {
    @AppStorage(SettingsKey.theme) private var theme: AppTheme = .auto
    @State private var selection: SidebarItem = .home
    /// The settings pane to show in the sheet, or `nil` while it is closed.
    @State private var settingsPane: SettingsPane?

    var body: some View {
        HStack(spacing: 0) {
            SidebarView(selection: $selection) { pane in
                settingsPane = pane
            }

            Rectangle()
                .fill(.primary.opacity(0.08))
                .frame(width: 1)

            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.contentBackground)
        }
        .ignoresSafeArea()
        .frame(minWidth: 860, minHeight: 640)
        .sheet(item: $settingsPane) { pane in
            SettingsView(initialPane: pane)
        }
        .onChange(of: theme, initial: true) {
            // Set on the app rather than with preferredColorScheme so sheets and
            // any other windows switch too.
            NSApp.appearance = theme.appearance
        }
    }

    /// Placeholder until each destination gets its own screen.
    private var detail: some View {
        VStack(spacing: 10) {
            Image(systemName: selection.symbolName)
                .font(.system(size: 34))
                .foregroundStyle(.tertiary)
            Text(selection.title)
                .font(.title2.weight(.semibold))
                .foregroundStyle(.primary.opacity(0.85))
        }
    }
}

#Preview {
    ContentView()
        .modelContainer(try! .inMemory())
        .environment(SpeechModelManager(engines: []))
}
