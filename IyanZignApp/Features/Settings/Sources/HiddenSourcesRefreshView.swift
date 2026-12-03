//
//  HiddenSourcesRefreshView.swift
//  IyanZign
//
//  Hidden subscription management. Hidden sources stay local and are skipped
//  during refreshes until they are revealed.
//

import SwiftUI

struct HiddenSourcesRefreshView: View {
    @Environment(IZCatalogModel.self)
    private var catalog

    private var hiddenSources: [IZSavedSource] {
        catalog.sources.filter(\.isHidden)
    }

    var body: some View {
        List {
            if hiddenSources.isEmpty {
                ContentUnavailableView(
                    "No hidden sources",
                    systemImage: "eye",
                    description: Text("Hidden sources are excluded from refreshes and remain restorable here.")
                )
            } else {
                Section("Hidden sources") {
                    ForEach(hiddenSources) { source in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(source.name)
                                Text(source.url.absoluteString)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Button("Reveal") {
                                catalog.setHidden(false, for: source)
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
            }
            Section {
                Button("Refresh visible sources") {
                    Task {
                        await catalog.refresh()
                    }
                }
                .disabled(catalog.isBusy)
            } footer: {
                Text("Only visible sources are contacted. A refresh never uploads the source list.")
            }
        }
        .navigationTitle("Hidden Sources")
    }
}

#Preview {
    NavigationStack {
        HiddenSourcesRefreshView()
            .environment(IZCatalogModel())
    }
}
