//
//  IZLibraryView.swift
//  IyanZign
//
//  Signed, downloaded, and imported artifacts in one place. Expiry, minimum OS,
//  encryption, pending signatures, storage cleanup, and batch actions are
//  presented as explicit, isolated operations.
//

import IyanZignCore
import SwiftUI

struct IZLibraryView: View {
    @Environment(IZAppModel.self)
    private var model
    @Environment(IZCredentialModel.self)
    private var credentials
    @Environment(IZCatalogModel.self)
    private var catalog

    @State private var segment: IZLibrarySegment = .signed
    @State private var selection: Set<String> = []
    @State private var isShowingTray = false
    @State private var isShowingActivity = false
    @State private var isShowingCleanup = false

    var body: some View {
        List(selection: $selection) {
            Section {
                Picker("Library segment", selection: $segment) {
                    ForEach(IZLibrarySegment.allCases) {
                        Text($0.title).tag($0)
                    }
                }
                .pickerStyle(.segmented)
                .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 10, trailing: 0))
            }
            switch segment {
            case .signed:
                signedSection
            case .downloaded:
                artifactSection(model.artifacts(in: .downloaded))
            case .imported:
                artifactSection(model.artifacts(in: .imported))
            }
            cleanupSection
        }
        .navigationTitle("Library")
        .appStoreHeader(
            updateCount: model.availableUpdates(in: catalog.catalog).count,
            avatar: nil,
            accountName: credentials.certificate?.commonName,
            onUpdates: {},
            onAccount: { model.route = .settings }
        )
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    isShowingTray = true
                } label: {
                    Label("Signing tray", systemImage: "tray.full")
                }
                .badge(model.signingQueue.count)
            }
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button {
                        isShowingActivity = true
                    } label: {
                        Label("Activity timeline", systemImage: "clock.arrow.circlepath")
                    }
                    Button {
                        isShowingCleanup = true
                    } label: {
                        Label("Clean up storage", systemImage: "sparkles")
                    }
                    if !selection.isEmpty {
                        Button(role: .destructive) {
                            model.removeArtifacts(selection)
                            selection.removeAll()
                        } label: {
                            Label("Delete selected", systemImage: "trash")
                        }
                    }
                } label: {
                    Label("More", systemImage: "ellipsis.circle")
                }
            }
            #if os(iOS)
            ToolbarItem(placement: .primaryAction) {
                EditButton()
            }
            #endif
        }
        .sheet(isPresented: $isShowingTray) {
            PendingSignTraySheet()
                .environment(model)
        }
        .sheet(isPresented: $isShowingActivity) {
            ActivityTimelineView()
                .environment(model)
        }
        .confirmationDialog(
            "Clean up superseded packages?",
            isPresented: $isShowingCleanup,
            titleVisibility: .visible
        ) {
            Button("Remove \(model.cleanupCandidates.count) item(s)", role: .destructive) {
                Task {
                    await model.cleanupSuperseded()
                }
            }
        } message: {
            let bytes = ByteCountFormatter.string(
                fromByteCount: model.cleanupCandidates.bytes,
                countStyle: .file
            )
            Text("This keeps the newest copy of each application. \(bytes) can be reclaimed.")
        }
        .safeAreaInset(edge: .bottom) {
            statusBar
        }
        .task {
            await model.refresh()
            if !model.signingQueue.isEmpty {
                segment = .imported
            }
        }
        .refreshable {
            await model.refresh()
        }
        .onChange(of: segment) {
            selection.removeAll()
        }
    }

    // MARK: - Signed

    @ViewBuilder private var signedSection: some View {
        let unmatched = model.applications.filter { app in
            !model.signedRecords.contains { $0.bundleIdentifier == app.sourceBundleIdentifier }
        }
        if model.signedRecords.isEmpty && unmatched.isEmpty {
            Section {
                ContentUnavailableView(
                    "No signed applications",
                    systemImage: "checkmark.seal",
                    description: Text("Sign a package and its expiry, identity, and renewal state appear here.")
                )
            }
        } else {
            if !model.signedRecords.isEmpty {
                Section("Signed applications") {
                    ForEach(model.signedRecords) { record in
                        signedRecordRow(record)
                    }
                }
            }
            if !unmatched.isEmpty {
                Section("Installed in the runtime") {
                    ForEach(unmatched) { app in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(app.displayName)
                                .font(.headline)
                            Text(app.bundleIdentifier)
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .swipeActions {
                            Button("Remove", role: .destructive) {
                                Task {
                                    await model.remove(app)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func signedRecordRow(_ record: IZSignedApplicationRecord) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(record.displayName)
                        .font(.headline)
                    Text(record.bundleIdentifier)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                expiryRing(for: record)
            }
            HStack(spacing: 8) {
                if let expires = record.expiresAt {
                    Text(expires, style: .relative)
                        .font(.caption.monospacedDigit())
                } else {
                    Text("No expiry recorded")
                        .font(.caption)
                }
                if record.isExpiringSoon {
                    StatusPillBadge(title: "Renews soon", systemImage: "clock", tint: .orange)
                }
            }
            .foregroundStyle(.secondary)
            HStack {
                Button("Renew") {
                    model.requeueSignedRecord(record)
                }
                .buttonStyle(.borderless)
                .font(.caption)
                Button("Remove", role: .destructive) {
                    model.removeSignedRecord(record, deletePackage: false)
                }
                .buttonStyle(.borderless)
                .font(.caption)
            }
        }
        .padding(.vertical, 4)
        .swipeActions {
            Button("Delete package", role: .destructive) {
                model.removeSignedRecord(record, deletePackage: true)
            }
            Button("Renew") {
                model.requeueSignedRecord(record)
            }
            .tint(.orange)
        }
    }

    private func expiryRing(for record: IZSignedApplicationRecord) -> some View {
        let fraction: Double
        if let expiry = record.expiresAt {
            let total: TimeInterval = 365 * 24 * 60 * 60
            fraction = min(1, max(0, expiry.timeIntervalSinceNow / total))
        } else {
            fraction = 0
        }
        return ZStack {
            Circle()
                .stroke(.quaternary, lineWidth: 4)
            Circle()
                .trim(from: 0, to: fraction)
                .stroke(
                    record.isExpired ? Color.red : (record.isExpiringSoon ? Color.orange : Color.green),
                    style: StrokeStyle(lineWidth: 4, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
            Text(record.expiresAt.map { "\($0.timeIntervalSinceNow.daysRemaining)" } ?? "—")
                .font(.caption2.monospacedDigit())
        }
        .frame(width: 42, height: 42)
        .accessibilityLabel("Expires in \(record.expiresAt?.timeIntervalSinceNow.daysRemaining ?? 0) days")
    }

    // MARK: - Artifacts

    @ViewBuilder
    private func artifactSection(_ artifacts: [IZLibraryArtifact]) -> some View {
        if artifacts.isEmpty {
            Section {
                ContentUnavailableView(
                    segment == .downloaded ? "No downloads" : "No imports",
                    systemImage: segment.symbol,
                    description: Text(
                        segment == .downloaded
                            ? "Packages downloaded from a source appear here."
                            : "Files from Files, the Share Sheet, WebDAV, or a browser appear here."
                    )
                )
            }
        } else {
            Section {
                ForEach(artifacts) { artifact in
                    artifactRow(artifact)
                }
                .onDelete { offsets in
                    let ids = Set(offsets.compactMap { index in
                        artifacts.indices.contains(index) ? artifacts[index].id : nil
                    })
                    model.removeArtifacts(ids)
                }
            } header: {
                Text("\(artifacts.count) item(s)")
                    .font(.caption.monospacedDigit())
            }
        }
    }

    private func artifactRow(_ artifact: IZLibraryArtifact) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(artifact.displayName)
                        .font(.headline)
                        .lineLimit(1)
                    if let bundle = artifact.bundleIdentifier {
                        Text(bundle)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                if let version = artifact.version {
                    Text(version)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 8) {
                Text(ByteCountFormatter.string(fromByteCount: artifact.byteCount, countStyle: .file))
                Text(artifact.modifiedAt, style: .date)
                if let minimum = artifact.minimumOSVersion {
                    StatusPillBadge(
                        title: "iOS \(minimum)+",
                        systemImage: "iphone",
                        tint: artifact.requiresNewerOS ? .orange : .secondary
                    )
                }
                if artifact.isEncrypted {
                    StatusPillBadge(title: "Encrypted", systemImage: "lock.fill", tint: .orange)
                }
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)
            HStack {
                if artifact.isPackage {
                    Button("Sign") {
                        model.queueArtifactForSigning(artifact)
                        isShowingTray = true
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                }
                ShareLink(item: artifact.url) {
                    Label("Share", systemImage: "square.and.arrow.up")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                Spacer(minLength: 0)
                if artifact.isEncrypted {
                    Text("Signing an encrypted binary may fail on device.")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
            }
        }
        .padding(.vertical, 4)
    }

    // MARK: - Cleanup & status

    @ViewBuilder private var cleanupSection: some View {
        let candidates = model.cleanupCandidates
        // `candidates` is a (count, bytes) tally, so there is no collection to
        // ask for emptiness.
        // swiftlint:disable:next empty_count
        if candidates.count > 0 {
            Section("Storage") {
                Button {
                    isShowingCleanup = true
                } label: {
                    Label(
                        "Clean \(candidates.count) superseded or duplicate package(s)",
                        systemImage: "sparkles"
                    )
                }
            }
        }
    }

    private var statusBar: some View {
        VStack(spacing: 6) {
            if !model.signingQueue.isEmpty {
                let active = model.signingQueue.first { $0.stage.isActive }
                ProgressView(
                    value: active?.progress ?? 0,
                    total: 1
                )
                .tint(.accentColor)
                Text(active?.detail ?? "Waiting to sign")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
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
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
    }
}

private extension TimeInterval {
    var daysRemaining: Int {
        max(0, Int(self / 86_400))
    }
}

#Preview {
    NavigationStack {
        IZLibraryView()
            .environment(IZAppModel())
    }
}
