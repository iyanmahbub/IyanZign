//
//  IZDiscoverDetailView.swift
//  IyanZign
//
//  One application, in full: screenshots, the release the catalog prefers, the
//  permissions the source declares, and every source that carries it. The
//  install button downloads through the source and hands the package to the
//  runtime, so a catalog entry and a library row are the same operation.
//

import IyanZignCore
import SwiftUI

struct IZDiscoverDetailView: View {
    let entry: IZCatalogEntry

    @Environment(IZAppModel.self)
    private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                if !entry.screenshots.isEmpty {
                    gallery
                }
                action
                if let summary = entry.app.summary, !summary.isEmpty {
                    section("About") {
                        Text(summary)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
                if !entry.app.permissions.isEmpty {
                    section("Permissions") {
                        ForEach(entry.app.permissions, id: \.self) { permission in
                            Label(permission, systemImage: "checkmark.shield")
                                .font(.footnote)
                        }
                    }
                }
                section("Versions") {
                    ForEach(entry.app.versions, id: \.version) { version in
                        versionRow(version)
                    }
                }
                section("Sources") {
                    ForEach(entry.sources) { source in
                        Label(source.name, systemImage: "square.stack.3d.down.right")
                            .font(.footnote)
                    }
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 18)
        }
        .navigationTitle(entry.app.name)
        .safeAreaInset(edge: .bottom) {
            statusBar
        }
    }

    // MARK: - Sections

    private var header: some View {
        HStack(alignment: .top, spacing: 16) {
            IZIconView(url: entry.app.iconURL, size: 84)
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.app.name)
                    .font(.title3.weight(.semibold))
                if let developer = entry.app.developer {
                    Text(developer)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                if let subtitle = entry.app.subtitle {
                    Text(subtitle)
                        .font(.footnote)
                        .foregroundStyle(.tertiary)
                }
                HStack(spacing: 8) {
                    Text(entry.app.catalogCategory.title)
                    Text(entry.sourceLabel)
                    if let version = entry.app.latestVersion {
                        Text(version.version)
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
    }

    private var gallery: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(entry.screenshots, id: \.absoluteString) { url in
                    AsyncImage(url: url) { phase in
                        if case .success(let image) = phase {
                            image
                                .resizable()
                                .scaledToFill()
                        } else {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(.quaternary)
                                .overlay { ProgressView() }
                        }
                    }
                    .frame(width: 148, height: 264)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }
        }
    }

    private var action: some View {
        Button {
            Task {
                await model.downloadAndInstall(entry)
            }
        } label: {
            HStack(spacing: 8) {
                if model.isBusy {
                    ProgressView()
                        .controlSize(.small)
                }
                Text(model.isBusy ? "Working…" : "Download & Install")
                    .frame(maxWidth: .infinity)
            }
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .disabled(model.isBusy || entry.app.latestVersion == nil)
    }

    private func versionRow(_ version: IZSourceVersion) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(version.version)
                    .font(.footnote.weight(.medium))
                Spacer(minLength: 0)
                if let date = version.date {
                    Text(date, format: .dateTime.year().month().day())
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 10) {
                if let size = version.sizeInBytes {
                    Text(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
                }
                if let minimumOS = version.minimumOSVersion {
                    Text("iOS \(minimumOS)+")
                }
            }
            .font(.caption2)
            .foregroundStyle(.tertiary)
        }
    }

    private func section<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.headline)
            content()
        }
    }

    private var statusBar: some View {
        HStack(spacing: 8) {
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
        IZDiscoverDetailView(
            entry: IZCatalogEntry(
                app: IZSourceApp(
                    id: "com.iyanzign.sample",
                    bundleIdentifier: "com.iyanzign.sample",
                    name: "Sample",
                    developer: "IyanZign",
                    category: "utilities",
                    versions: [
                        IZSourceVersion(
                            version: "1.0",
                            date: Date(),
                            downloadURL: URL(string: "https://example.com/sample.ipa") ?? URL(fileURLWithPath: "/")
                        )
                    ],
                    summary: "A sample application used by the preview.",
                    source: IZCatalogSource(name: "Preview", feedURL: URL(fileURLWithPath: "/"))
                ),
                sources: [IZCatalogSource(name: "Preview", feedURL: URL(fileURLWithPath: "/"))],
                screenshots: []
            )
        )
        .environment(IZAppModel())
    }
}
