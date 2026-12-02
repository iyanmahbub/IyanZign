//
//  IZLibraryView.swift
//  IyanZign
//
//  Installed applications. Each row shows the identifier a virtual installation
//  presents, which is what distinguishes two copies of the same application.
//

import IyanZignCore
import SwiftUI

struct IZLibraryView: View {
    @Environment(IZAppModel.self)
    private var model

    var body: some View {
        List {
            if model.applications.isEmpty {
                ContentUnavailableView(
                    "No applications",
                    systemImage: "square.stack.3d.up.slash",
                    description: Text("Install a signed package to run it inside the virtual runtime.")
                )
            } else {
                ForEach(model.applications) { app in
                    row(for: app)
                }
            }
        }
        .navigationTitle("Library")
        .safeAreaInset(edge: .bottom) {
            statusBar
        }
        .task {
            await model.refresh()
        }
        .refreshable {
            await model.refresh()
        }
    }

    private func row(for app: IZVirtualApp) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(app.displayName)
                .font(.headline)
            Text(app.bundleIdentifier)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(app.sourceBundleIdentifier)
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 2)
        .swipeActions {
            Button("Remove", role: .destructive) {
                Task {
                    await model.remove(app)
                }
            }
        }
    }

    private var statusBar: some View {
        HStack(spacing: 8) {
            if model.isBusy {
                ProgressView()
                    .controlSize(.small)
            }
            Text(model.statusMessage)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
    }
}

#Preview {
    NavigationStack {
        IZLibraryView()
            .environment(IZAppModel())
    }
}
