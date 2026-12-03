//
//  HomeCommandCenterView.swift
//  IyanZign
//
//  Launch surface: signing health, expiring applications, the unified importer,
//  direct-link intake, virtual containers, and repository highlights.
//

import IyanZignCore
import SwiftUI

struct HomeCommandCenterView: View {
    @Environment(IZAppModel.self)
    private var model
    @Environment(IZCatalogModel.self)
    private var catalog
    @Environment(IZCredentialModel.self)
    private var credentials

    @State private var isImporterPresented = false
    @State private var isSigningTrayPresented = false
    @State private var isDropPresented = false

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 18) {
                signingSummary
                ExpiringAppsRibbonView(
                    records: model.signedRecords.filter(\.isExpiringSoon),
                    renewAll: {
                        Task {
                            await model.renewAll()
                        }
                    }
                )
                UnifiedImportOrbView(isPresented: $isImporterPresented) { urls in
                    Task {
                        await importFiles(urls)
                    }
                }
                DirectLinkImportBar { resolution in
                    Task {
                        await handle(resolution)
                    }
                }
                statusPills
                updatesCard
                if !model.signingQueue.isEmpty {
                    signingQueueCard
                }
                virtualContainersCard
                repositoryHighlights
            }
            .padding(.horizontal)
            .padding(.vertical, 16)
        }
        .navigationTitle("Home")
        .appStoreHeader(
            updateCount: model.availableUpdates(in: catalog.catalog).count,
            avatar: nil,
            accountName: credentials.certificate?.commonName,
            onUpdates: { model.route = .library },
            onAccount: { model.route = .settings }
        )
        .refreshable {
            await model.refresh()
            await catalog.refresh()
            credentials.reload()
        }
        .task {
            await model.refresh()
        }
        .onChange(of: model.quickAction) { _, action in
            guard let action else {
                return
            }
            switch action {
            case .importPackage:
                isImporterPresented = true
            case .renewAll:
                Task {
                    await model.renewAll()
                }
            case .activateJIT:
                Task {
                    await model.enableJIT()
                }
            case .startDrop:
                isDropPresented = true
            }
            model.quickAction = nil
        }
        .sheet(isPresented: $isSigningTrayPresented) {
            PendingSignTraySheet()
                .environment(model)
        }
        .sheet(isPresented: $isDropPresented) {
            WiFiWebDAVDropView()
                .environment(model)
        }
        .navigationDestination(for: String.self) { identifier in
            if let entry = catalog.catalog.entries.first(where: { $0.id == identifier }) {
                AppDetailSheetView(entry: entry)
            }
        }
    }

    // MARK: - Sections

    private var signingSummary: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Signing identity")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(credentials.certificate?.commonName ?? "No certificate imported")
                        .font(.title3.weight(.semibold))
                        .lineLimit(2)
                    if let profile = credentials.profile {
                        Text(profile.name)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 6) {
                    Label(
                        credentials.certificate?.statusLabel ?? "Not ready",
                        systemImage: credentials.certificate == nil ? "xmark.seal" : "checkmark.seal.fill"
                    )
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(credentials.certificate?.expiresSoon == true ? .orange : .green)
                    if let days = credentials.profile?.daysRemaining {
                        Text("\(days) days left")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            NavigationLink {
                WalletCertificateCardView()
                    .environment(credentials)
                    .environment(model)
            } label: {
                Label("Open certificate wallet", systemImage: "wallet.pass")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
        }
        .padding(16)
        .background(
            LinearGradient(
                colors: [.indigo.opacity(0.22), .purple.opacity(0.12), .clear],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
    }

    private var statusPills: some View {
        HStack(spacing: 10) {
            Button {
                Task {
                    if model.tunnelActive {
                        await model.stopTunnel()
                    } else {
                        await model.startTunnel()
                    }
                }
            } label: {
                Label(
                    model.tunnelActive ? "Loopback active" : "Loopback off",
                    systemImage: model.tunnelActive ? "bolt.horizontal.circle.fill" : "bolt.horizontal.circle"
                )
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            Button {
                Task {
                    await model.enableJIT()
                }
            } label: {
                Label("1-Tap JIT", systemImage: "bolt.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .disabled(model.isBusy)
        }
        .font(.caption.weight(.semibold))
    }

    private var signingQueueCard: some View {
        Button {
            isSigningTrayPresented = true
        } label: {
            HStack {
                Label(
                    "\(model.signingQueue.count) package(s) in the signing tray",
                    systemImage: "tray.full"
                )
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .foregroundStyle(.secondary)
            }
            .padding(14)
            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
    }

    private var virtualContainersCard: some View {
        NavigationLink {
            VirtualContainersView()
                .environment(model)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "shippingbox")
                    .font(.title2)
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Virtual Containers")
                        .font(.headline)
                    let cloned = model.applications.filter {
                        $0.bundleIdentifier != $0.sourceBundleIdentifier
                    }.count
                    Text("\(model.applications.count) isolated app(s) · \(cloned) cloned")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .foregroundStyle(.tertiary)
            }
            .padding(16)
            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 18))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private var updatesCard: some View {
        let updates = model.availableUpdates(in: catalog.catalog)
        if !updates.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                let headline = updates.count == 1
                    ? "1 installed app has a new release"
                    : "\(updates.count) installed apps have a new release"
                Label(headline, systemImage: "arrow.down.circle")
                .font(.subheadline.weight(.semibold))
                ForEach(updates.prefix(3)) { entry in
                    HStack(spacing: 10) {
                        IZIconView(url: entry.app.iconURL, size: 32)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(entry.app.name)
                                .font(.subheadline)
                                .lineLimit(1)
                            if let served = entry.app.latestVersion?.version {
                                Text("Serves \(served)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer(minLength: 8)
                        Button("Install") {
                            Task {
                                await model.downloadAndInstall(entry)
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(model.isBusy)
                    }
                }
                if updates.count > 3 {
                    Text("And \(updates.count - 3) more in Discover.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(14)
            .background(
                .quaternary.opacity(0.4),
                in: RoundedRectangle(cornerRadius: 18, style: .continuous)
            )
        }
    }

    private var repositoryHighlights: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Repository highlights")
                    .font(.headline)
                Spacer(minLength: 8)
                NavigationLink("Discover") {
                    IZDiscoverView()
                        .environment(catalog)
                        .environment(model)
                }
                .font(.footnote)
            }
            if catalog.isEmpty {
                Text(catalog.statusMessage)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(catalog.catalog.entries.prefix(4)) { entry in
                    NavigationLink(value: entry.id) {
                        HStack(spacing: 12) {
                            IZIconView(url: entry.app.iconURL, size: 44)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.app.name)
                                    .font(.subheadline.weight(.medium))
                                    .lineLimit(1)
                                Text(entry.sourceLabel)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                            if let version = entry.app.latestVersion {
                                Text(version.version)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(16)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 18))
    }

    // MARK: - Actions

    private func importFiles(_ urls: [URL]) async {
        for url in urls {
            if url.pathExtension.lowercased() == "json" {
                let accessing = url.startAccessingSecurityScopedResource()
                let data = try? Data(contentsOf: url)
                if accessing {
                    url.stopAccessingSecurityScopedResource()
                }
                if let data {
                    await catalog.importSources(from: data)
                }
            } else {
                await model.importDroppedFile(url)
            }
        }
    }

    private func handle(_ resolution: IZDirectLinkResolution) async {
        switch resolution {
        case .package(let url):
            await model.downloadDirectPackage(url)
        case .source(let url):
            await catalog.addSource(url.absoluteString)
        case .beta:
            break
        case .unknown:
            model.statusMessage = "That link is not something this build can import."
        }
    }
}
