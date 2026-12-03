//
//  AppDetailSheetView.swift
//  IyanZign
//
//  One application, in full: artwork with a zoom gallery, the release history
//  across every source, the permissions the sources declare, and a source and
//  version switcher so the user chooses which copy to install.
//

import IyanZignCore
import SwiftUI

struct AppDetailSheetView: View {
    let entry: IZCatalogEntry

    @Environment(IZAppModel.self)
    private var model
    @Environment(\.dismiss)
    private var dismiss

    @State private var selectedVariantID: String?
    @State private var selectedVersionID: String?
    @State private var zoomedScreenshot: IZZoomedScreenshot?

    private var variants: [IZSourceApp] {
        entry.variants.isEmpty ? [entry.app] : entry.variants
    }

    private var selectedVariant: IZSourceApp {
        variants.first { $0.source.id == selectedVariantID } ?? entry.app
    }

    private var offers: [IZCatalogVersionOffer] {
        entry.versionOffers.filter { $0.app.source.id == selectedVariant.source.id }
    }

    private var selectedOffer: IZCatalogVersionOffer? {
        offers.first { $0.id == selectedVersionID } ?? offers.first
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    header
                    if !entry.screenshots.isEmpty {
                        gallery
                    }
                    installSection
                    if let summary = selectedVariant.summary, !summary.isEmpty {
                        section("About") {
                            Text(summary)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                    }
                    if !selectedVariant.permissionDetails.isEmpty {
                        section("Permissions") {
                            ForEach(selectedVariant.permissionDetails) { permission in
                                VStack(alignment: .leading, spacing: 2) {
                                    Label(permission.name, systemImage: "checkmark.shield")
                                        .font(.footnote.weight(.medium))
                                    if let reason = permission.reason, !reason.isEmpty {
                                        Text(reason)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .padding(.vertical, 2)
                            }
                        }
                    } else if !selectedVariant.permissions.isEmpty {
                        section("Permissions") {
                            ForEach(selectedVariant.permissions, id: \.self) { permission in
                                Label(permission, systemImage: "checkmark.shield")
                                    .font(.footnote)
                            }
                        }
                    }
                    section("Release history") {
                        if offers.isEmpty {
                            Text("No downloadable release is listed for this source.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        } else {
                            Picker("Version", selection: $selectedVersionID) {
                                ForEach(offers) { offer in
                                    Text(offer.version.version).tag(offer.id as String?)
                                }
                            }
                            .pickerStyle(.menu)
                            if let offer = selectedOffer {
                                versionDetail(offer)
                            }
                            ForEach(offers) { offer in
                                versionRow(offer)
                            }
                        }
                    }
                    if variants.count > 1 {
                        section("Source") {
                            Picker("Serving source", selection: $selectedVariantID) {
                                ForEach(variants, id: \.source.id) { variant in
                                    Text(variant.source.name).tag(variant.source.id as String?)
                                }
                            }
                            .pickerStyle(.menu)
                            Text("Switching source keeps the same application and changes which release list is shown.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    section("Available from") {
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
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
            .sheet(item: $zoomedScreenshot) { screenshot in
                ScreenshotZoomView(url: screenshot.url)
            }
            .onAppear {
                selectedVariantID = entry.app.source.id
                selectedVersionID = offers.first?.id
            }
            .onChange(of: selectedVariantID) { _, _ in
                selectedVersionID = offers.first?.id
            }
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
        VStack(alignment: .leading, spacing: 8) {
            Text("Screenshots")
                .font(.headline)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(entry.screenshots, id: \.absoluteString) { url in
                        Button {
                            zoomedScreenshot = IZZoomedScreenshot(url)
                        } label: {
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
                        .buttonStyle(.plain)
                        .accessibilityLabel("Zoom screenshot")
                    }
                }
            }
        }
    }

    private var installSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            MorphingInstallButton(entry: entry, offer: selectedOffer)
                .environment(model)
            if let downgrade = downgradeWarning {
                Label(downgrade, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .accessibilityLabel("Downgrade warning: \(downgrade)")
            }
            if let target = selectedOffer?.version.targetBundleIdentifier,
               target != selectedOffer?.app.bundleIdentifier {
                Text("This release targets \(target).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var downgradeWarning: String? {
        guard let offer = selectedOffer,
              let bundle = offer.app.bundleIdentifier?.lowercased(),
              let installed = model.installedVersions(of: bundle).first,
              entry.isDowngrade(offer: offer, installedVersion: installed) else {
            return nil
        }
        return "Version \(offer.version.version) is older than the installed \(installed). "
            + "Installing it replaces the newer copy."
    }

    private func versionDetail(_ offer: IZCatalogVersionOffer) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                if let size = offer.version.sizeInBytes {
                    Text(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
                }
                if let minimumOS = offer.version.minimumOSVersion {
                    Text("iOS \(minimumOS)+")
                }
                if let build = offer.version.buildVersion {
                    Text("Build \(build)")
                }
                if let date = offer.version.date {
                    Text(date, format: .dateTime.year().month().day())
                }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
            if let notes = offer.version.notes, !notes.isEmpty {
                Text(notes)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    private func versionRow(_ offer: IZCatalogVersionOffer) -> some View {
        Button {
            selectedVersionID = offer.id
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(offer.version.version)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.primary)
                    Text(offer.app.source.name)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                if selectedOffer?.id == offer.id {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.tint)
                }
            }
            .padding(.vertical, 4)
        }
        .buttonStyle(.plain)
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
}

/// Full-screen screenshot with pinch and drag zoom.
private struct ScreenshotZoomView: View {
    let url: URL

    @Environment(\.dismiss)
    private var dismiss
    @State private var scale: CGFloat = 1
    @State private var offset = CGSize.zero

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                AsyncImage(url: url) { phase in
                    if case .success(let image) = phase {
                        image
                            .resizable()
                            .scaledToFit()
                            .scaleEffect(scale)
                            .offset(offset)
                            .gesture(
                                MagnificationGesture()
                                    .onChanged { value in
                                        scale = max(1, min(5, value))
                                    }
                                    .onEnded { _ in
                                        if scale < 1.05 {
                                            scale = 1
                                            offset = .zero
                                        }
                                    }
                            )
                            .gesture(
                                DragGesture()
                                    .onChanged { value in
                                        if scale > 1 {
                                            offset = value.translation
                                        }
                                    }
                            )
                    } else {
                        ProgressView()
                            .tint(.white)
                    }
                }
                .padding()
            }
            .navigationTitle("Screenshot")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
        }
    }
}

/// One screenshot that can be presented by identity.
private struct IZZoomedScreenshot: Identifiable {
    let id: String
    let url: URL

    init(_ url: URL) {
        self.id = url.absoluteString
        self.url = url
    }
}
