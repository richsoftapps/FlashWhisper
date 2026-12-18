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
    @State private var selection: SidebarItem = .home

    var body: some View {
        HStack(spacing: 0) {
            SidebarView(selection: $selection)

            Rectangle()
                .fill(.white.opacity(0.08))
                .frame(width: 1)

            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(red: 0.15, green: 0.15, blue: 0.15))
        }
        .ignoresSafeArea()
        .frame(minWidth: 860, minHeight: 580)
        .preferredColorScheme(.dark)
    }

    /// Placeholder until each destination gets its own screen.
    private var detail: some View {
        VStack(spacing: 10) {
            Image(systemName: selection.symbolName)
                .font(.system(size: 34))
                .foregroundStyle(.white.opacity(0.35))
            Text(selection.title)
                .font(.title2.weight(.semibold))
                .foregroundStyle(.white.opacity(0.85))
        }
    }
}

#Preview {
    ContentView()
        .modelContainer(try! .inMemory())
}
