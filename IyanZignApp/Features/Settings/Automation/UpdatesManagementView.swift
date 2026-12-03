//
//  UpdatesManagementView.swift
//  IyanZign
//
//  One place for automatic update policy, pending releases, per-version holds,
//  and the renewal safety net. The same policy feeds the Home badge and the
//  background renewal pass.
//

import IyanZignCore
import SwiftUI

struct UpdatesManagementView: View {
    @Environment(IZAppModel.self)
    private var model
    @Environment(IZCatalogModel.self)
    private var catalog
    @Environment(AutoRenewalCoordinator.self)
    private var coordinator
    @Bindable private var updates = IZUpdatePreferences.shared
    private var updatePreferences: IZUpdatePreferences { updates }

    private var pending: [IZCatalogEntry] {
        model.availableUpdates(in: catalog.catalog)
    }

    var body: some View {
        Form {
            policySection
            pendingSection
            recentlyUpdatedSection
            sourceSection
            applicationSection
            renewalSection
        }
        .formStyle(.grouped)
        .navigationTitle("Updates")
        .refreshable {
            await catalog.refresh()
            await coordinator.checkForUpdates()
        }
    }

    private var policySection: some View {
        Section("Automatic updates") {
            Toggle("Check for updates", isOn: $updates.automaticallyChecks)
            Picker("Schedule", selection: $updates.schedule) {
                ForEach(IZUpdateSchedule.allCases) {
                    Text($0.title).tag($0)
                }
            }
            Toggle("Install on Wi-Fi only", isOn: $updates.wifiOnly)
            Toggle("Install during night window", isOn: $updates.nightInstallsOnly)
            if updates.nightInstallsOnly {
                Stepper(
                    "Starts at \(updates.nightStartHour):00",
                    value: $updates.nightStartHour,
                    in: 0...23
                )
                .font(.body.monospacedDigit())
                Stepper(
                    "Ends at \(updates.nightEndHour):00",
                    value: $updates.nightEndHour,
                    in: 0...23
                )
                .font(.body.monospacedDigit())
            }
            if let next = coordinator.nextScheduledCatalogCheck {
                LabeledContent(
                    "Next check",
                    value: next.formatted(date: .abbreviated, time: .shortened)
                )
                .font(.body.monospacedDigit())
            }
        }
    }

    private var pendingSection: some View {
        Section("Pending") {
            if pending.isEmpty {
                ContentUnavailableView(
                    "Up to date",
                    systemImage: "checkmark.circle",
                    description: Text("Installed applications match the releases your sources serve.")
                )
            } else {
                ForEach(pending) { entry in
                    pendingRow(entry)
                }
                Button {
                    Task {
                        await model.updateAll(pending)
                    }
                } label: {
                    Label("Update All", systemImage: "arrow.down.circle.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.isBusy)
            }
        }
    }

    private func pendingRow(_ entry: IZCatalogEntry) -> some View {
        let bundle = entry.app.bundleIdentifier?.lowercased() ?? ""
        return HStack(spacing: 12) {
            IZIconView(url: entry.app.iconURL, size: 38)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.app.name)
                    .lineLimit(1)
                if let version = entry.app.latestVersion?.version {
                    Text(version)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            Menu {
                Button("Update") {
                    Task {
                        await model.downloadAndInstall(entry)
                    }
                }
                Button("Skip this version") {
                    if let version = entry.app.latestVersion?.version {
                        updatePreferences.skip(version: version, for: bundle)
                    }
                }
                Button("Hold this app") {
                    updatePreferences.hold(bundle)
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .accessibilityLabel("Update actions for \(entry.app.name)")
        }
    }

    @ViewBuilder
    private var recentlyUpdatedSection: some View {
        Section("Recently updated") {
            if updatePreferences.recentUpdates.isEmpty {
                Text("Completed updates appear here.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(updatePreferences.recentUpdates) { update in
                            VStack(alignment: .leading, spacing: 5) {
                                Text(update.displayName)
                                    .font(.subheadline.weight(.medium))
                                    .lineLimit(1)
                                Text("\(update.fromVersion) → \(update.toVersion)")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                Text(update.completedAt, style: .relative)
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                            .frame(width: 158, alignment: .leading)
                            .izBorderedCard(padding: 12)
                        }
                    }
                }
                Button("Clear history", role: .destructive) {
                    updatePreferences.clearRecent()
                }
                .font(.footnote)
            }
        }
    }

    private var sourceSection: some View {
        Section("Sources") {
            ForEach(catalog.sources) { source in
                Toggle(
                    isOn: Binding(
                        get: { updatePreferences.isSourceEnabled(source.url.absoluteString) },
                        set: { updatePreferences.setSource(source.url.absoluteString, enabled: $0) }
                    )
                ) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(source.name)
                        Text(source.url.host() ?? source.url.absoluteString)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private var applicationSection: some View {
        Section("Applications") {
            if model.applications.isEmpty {
                Text("Installed applications appear here after the first install.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(model.applications) { app in
                    Toggle(
                        isOn: Binding(
                            get: { updatePreferences.isApplicationEnabled(app.sourceBundleIdentifier) },
                            set: {
                                updatePreferences.setApplication(app.sourceBundleIdentifier, enabled: $0)
                            }
                        )
                    ) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(app.displayName)
                            Text(app.sourceBundleIdentifier)
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                    .swipeActions {
                        Button("Hold") {
                            updatePreferences.hold(app.sourceBundleIdentifier)
                        }
                        .tint(.orange)
                    }
                }
                Button("Resume every held application") {
                    for app in model.applications {
                        updatePreferences.resume(app.sourceBundleIdentifier)
                    }
                }
            }
        }
    }

    private var renewalSection: some View {
        Section("Self-healing renewal") {
            Toggle(
                "Renew before certificate expiry",
                isOn: Binding(
                    get: { coordinator.automaticallyRenews },
                    set: { coordinator.automaticallyRenews = $0 }
                )
            )
            if let next = coordinator.nextRenewalDate {
                LabeledContent(
                    "Next renewal check",
                    value: next.formatted(date: .abbreviated, time: .shortened)
                )
            }
            Button("Renew expiring applications now") {
                Task {
                    await model.renewAll()
                }
            }
            .disabled(model.isBusy)
            Text(
                "Retained packages are re-signed before their profile expires. "
                    + "A missing package is reported and skipped so the queue keeps moving."
            )
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
    }
}

#Preview {
    NavigationStack {
        UpdatesManagementView()
            .environment(IZAppModel())
            .environment(IZCatalogModel())
            .environment(IZCredentialModel())
            .environment(IZUpdatePreferences.shared)
            .environment(AutoRenewalCoordinator())
    }
}
