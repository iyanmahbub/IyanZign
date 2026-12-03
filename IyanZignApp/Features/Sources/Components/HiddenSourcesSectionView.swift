//
//  HiddenSourcesSectionView.swift
//  IyanZign
//
//  Hidden subscriptions stay visible in one place so they can be restored.
//

import SwiftUI

struct HiddenSourcesSectionView: View {
    let sources: [IZSavedSource]
    let onReveal: (IZSavedSource) -> Void

    var body: some View {
        if !sources.isEmpty {
            Section("Hidden") {
                ForEach(sources) { source in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(source.name)
                            Text(source.url.absoluteString)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        Button("Show") {
                            onReveal(source)
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
        }
    }
}
