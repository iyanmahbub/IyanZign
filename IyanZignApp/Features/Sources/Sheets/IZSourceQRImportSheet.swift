//
//  IZSourceQRImportSheet.swift
//  IyanZign
//
//  Adding a source from a QR code. Codes travel through screenshots, photos and
//  images received in a chat, so the sheet reads the picture the user already has
//  instead of opening the camera. A code is decoded with Core Image, handed back
//  as the address, and the catalog decides whether the feed is worth keeping.
//

import CoreImage
import PhotosUI
import SwiftUI

struct IZSourceQRImportSheet: View {
    let onAdd: (String) -> Void

    @Environment(\.dismiss)
    private var dismiss

    @State private var selection: PhotosPickerItem?
    @State private var isDecoding = false
    @State private var failure: String?
    @State private var manualAddress = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    PhotosPicker(selection: $selection, matching: .images) {
                        Label("Choose a QR code image", systemImage: "qrcode.viewfinder")
                    }
                    if isDecoding {
                        HStack(spacing: 8) {
                            ProgressView()
                                .controlSize(.small)
                            Text("Reading the code…")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("From an image")
                } footer: {
                    Text(
                        "Screenshots of a shared source link work too. The code is read from the "
                            + "image, so no camera permission is requested."
                    )
                    .font(.footnote)
                }

                if let failure {
                    Section {
                        Label(failure, systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                }

                Section("Or type the address") {
                    TextField("https://example.com/apps.json", text: $manualAddress, axis: .vertical)
                        .autocorrectionDisabled()
                        .labelsHidden()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                        #endif
                    Button("Add this address") {
                        submit(manualAddress)
                    }
                    .disabled(manualAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .navigationTitle("Scan a QR Code")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                    }
                }
            }
            .onChange(of: selection) {
                guard let selection else {
                    return
                }
                Task {
                    await decode(selection)
                }
            }
        }
    }

    private func decode(_ item: PhotosPickerItem) async {
        isDecoding = true
        failure = nil
        defer {
            isDecoding = false
        }
        guard let data = try? await item.loadTransferable(type: Data.self) else {
            failure = "That image could not be read."
            return
        }
        guard let code = Self.message(in: data) else {
            failure = "No QR code was found in that image."
            return
        }
        submit(code)
    }

    private func submit(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return
        }
        onAdd(trimmed)
        dismiss()
    }

    /// The payload of the first QR code found in `data`, if there is one.
    static func message(in data: Data) -> String? {
        guard let image = CIImage(data: data) else {
            return nil
        }
        let detector = CIDetector(
            ofType: CIDetectorTypeQRCode,
            context: CIContext(),
            options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]
        )
        let codes = detector?.features(in: image) as? [CIQRCodeFeature] ?? []
        return codes
            .compactMap(\.messageString)
            .first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }
}

#Preview {
    IZSourceQRImportSheet { _ in }
}
