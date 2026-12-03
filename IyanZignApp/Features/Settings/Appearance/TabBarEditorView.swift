//
//  IZTabCustomizationView.swift
//  IyanZign
//
//  Five destinations are available and the bar shows the ones the user keeps.
//  Order is the list order; the toggle is the eye. The bar never drops below two
//  tabs, so the last two rows refuse to switch off instead of silently undoing
//  the change later.
//

import SwiftUI

struct IZTabCustomizationView: View {
    @Environment(IZTabPreferences.self)
    private var preferences

    var body: some View {
        List {
            Section {
                ForEach(preferences.order) { route in
                    row(for: route)
                }
                .onMove { source, destination in
                    preferences.move(fromOffsets: source, toOffset: destination)
                }
            } header: {
                Text("Tabs")
            } footer: {
                Text("Drag to reorder. The bar always keeps at least two tabs.")
                    .font(.footnote)
            }
            Section {
                Button("Restore the default order") {
                    preferences.reset()
                }
                .disabled(preferences.showsEverything && preferences.order == IZRoute.tabs)
            }
        }
        .navigationTitle("Tabs")
        #if os(iOS)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                EditButton()
            }
        }
        #endif
    }

    private func row(for route: IZRoute) -> some View {
        HStack(spacing: 12) {
            Label(route.title, systemImage: route.symbolName)
            Spacer(minLength: 8)
            Toggle(
                route.title,
                isOn: Binding(
                    get: { preferences.isVisible(route) },
                    set: { preferences.setVisible($0, for: route) }
                )
            )
            .labelsHidden()
            .disabled(!preferences.canHide(route))
        }
    }
}

#Preview {
    NavigationStack {
        IZTabCustomizationView()
            .environment(IZTabPreferences())
    }
}
