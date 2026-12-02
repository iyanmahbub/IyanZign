//
//  ContainerFileBrowserView.swift
//  IyanZign
//
//  Browses the selected virtual application's data container. Navigation stays
//  inside the supplied root; deleting an item removes it from that container
//  only, never from another clone.
//

import IyanZignCore
import SwiftUI

struct ContainerFileBrowserView: View {
    let root: URL

    @State private var current: URL
    @State private var entries: [URL] = []
    @State private var failure: String?

    init(root: URL) {
        self.root = root
        _current = State(initialValue: root)
    }

    var body: some View {
        List {
            if let failure {
                Text(failure)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
            if current.standardizedFileURL != root.standardizedFileURL {
                Button {
                    current = current.deletingLastPathComponent()
                    load()
                } label: {
                    Label("Up", systemImage: "arrow.turn.left.up")
                }
            }
            ForEach(entries, id: \.path) { url in
                if isDirectory(url) {
                    Button {
                        current = url
                        load()
                    } label: {
                        Label(url.lastPathComponent, systemImage: "folder")
                    }
                    .buttonStyle(.plain)
                } else {
                    HStack {
                        Label(url.lastPathComponent, systemImage: "doc")
                        Spacer(minLength: 8)
                        Text(size(of: url))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .swipeActions {
                        Button("Delete", role: .destructive) {
                            delete(url)
                        }
                    }
                }
            }
            if entries.isEmpty {
                ContentUnavailableView(
                    "Empty folder",
                    systemImage: "folder",
                    description: Text(current.path)
                )
            }
        }
        .navigationTitle(current.lastPathComponent)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                ShareLink(item: current)
            }
        }
        .task {
            load()
        }
    }

    private func load() {
        do {
            let contents = try FileManager.default.contentsOfDirectory(
                at: current,
                includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey]
            )
            entries = contents.sorted { left, right in
                let leftDirectory = isDirectory(left)
                let rightDirectory = isDirectory(right)
                if leftDirectory != rightDirectory {
                    return leftDirectory
                }
                return left.lastPathComponent.localizedStandardCompare(right.lastPathComponent) == .orderedAscending
            }
            failure = nil
        } catch {
            entries = []
            failure = IZDiagnostics.describe(error)
        }
    }

    private func delete(_ url: URL) {
        do {
            try FileManager.default.removeItem(at: url)
            load()
        } catch {
            failure = IZDiagnostics.describe(error)
        }
    }

    private func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
    }

    private func size(of url: URL) -> String {
        let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
}

#Preview {
    NavigationStack {
        ContainerFileBrowserView(root: FileManager.default.temporaryDirectory)
    }
}
