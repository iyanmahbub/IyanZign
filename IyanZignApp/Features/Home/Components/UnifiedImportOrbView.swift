//
//  UnifiedImportOrbView.swift
//  IyanZign
//
//  One round control for every importable artifact: applications, signing
//  material, certificate archives, injection libraries, and backups.
//

import SwiftUI
import UniformTypeIdentifiers

struct UnifiedImportOrbView: View {
    @Binding var isPresented: Bool
    let importFiles: ([URL]) -> Void

    var body: some View {
        VStack(spacing: 10) {
            Button {
                isPresented = true
            } label: {
                ZStack {
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [.accentColor, .purple, .pink],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 82, height: 82)
                        .shadow(color: .accentColor.opacity(0.35), radius: 16, y: 8)
                    Image(systemName: "plus")
                        .font(.system(size: 34, weight: .semibold))
                        .foregroundStyle(.white)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Import")
            .accessibilityHint("Imports applications, certificates, libraries, and backups")
            Text("Import anything")
                .font(.subheadline.weight(.semibold))
            Text("IPA · P12 · Provision · ZIP · DYLIB · DEB · Framework · Backup")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .fileImporter(
            isPresented: $isPresented,
            allowedContentTypes: [.item],
            allowsMultipleSelection: true
        ) { result in
            if case .success(let urls) = result {
                importFiles(urls)
            }
        }
    }
}
