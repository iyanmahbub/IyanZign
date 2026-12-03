//
//  TabBarEditorView.swift
//  IyanZign
//
//  The five destinations are fixed, so this screen explains the layout and
//  chooses the launch destination instead of offering a custom bar. Discovery
//  and Home remain the two places a user starts from; everything else is one tap
//  away in the same order on every device.
//

import SwiftUI

struct IZTabBarEditorView: View {
    @Environment(IZTabPreferences.self)
    private var preferences

    var body: some View {
        List {
            Section {
                ForEach(IZTabPreferences.order) { route in
                    Label(route.title, systemImage: route.symbolName)
                }
            } header: {
                Text("Tabs")
            } footer: {
                Text("Discover, Home, Library, Certificates, and Settings keep this order on every device.")
                    .font(.footnote)
            }
            Section("Launch") {
                Picker(
                    "Open on",
                    selection: Binding(
                        get: { preferences.launchRoute },
                        set: { preferences.launchRoute = $0 }
                    )
                ) {
                    ForEach(IZTabPreferences.order) { route in
                        Label(route.title, systemImage: route.symbolName).tag(route)
                    }
                }
            }
        }
        .navigationTitle("Tabs")
    }
}

#Preview {
    NavigationStack {
        IZTabBarEditorView()
            .environment(IZTabPreferences())
    }
}
