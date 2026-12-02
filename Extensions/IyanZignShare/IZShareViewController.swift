//
//  IZShareViewController.swift
//  IyanZignShare
//
//  Share sheet extension. A package shared from Files or Safari is copied into
//  the App Group inbox, where the application picks it up on its next refresh.
//

@preconcurrency import Foundation
import IyanZignShared
@preconcurrency import UIKit

/// Principal class of the share extension.
final class IZShareViewController: UIViewController {
    private let statusLabel = UILabel()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.textAlignment = .center
        statusLabel.numberOfLines = 0
        statusLabel.text = "Preparing the package…"
        view.addSubview(statusLabel)
        NSLayoutConstraint.activate([
            statusLabel.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
            statusLabel.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
            statusLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        let providers = (extensionContext?.inputItems as? [NSExtensionItem])?
            .compactMap(\.attachments)
            .flatMap { $0 } ?? []
        Task {
            await deliver(providers)
        }
    }

    // MARK: - Private

    private func deliver(_ providers: [NSItemProvider]) async {
        var delivered = 0
        var rejected = 0
        for provider in providers {
            if let url = await loadURL(from: provider), url.isFileURL {
                do {
                    _ = try IZAppGroupStore.deposit(fileAt: url)
                    delivered += 1
                } catch {
                    rejected += 1
                }
                continue
            }
            if let link = await loadWebLink(from: provider) {
                do {
                    _ = try IZAppGroupStore.deposit(link: link)
                    delivered += 1
                } catch {
                    rejected += 1
                }
                continue
            }
            rejected += 1
        }
        complete(delivered: delivered, rejected: rejected)
    }

    /// A shared web address, which is a source feed or a package link.
    private func loadWebLink(from provider: NSItemProvider) async -> String? {
        if provider.hasItemConformingToTypeIdentifier("public.url") {
            if let item = try? await provider.loadItem(forTypeIdentifier: "public.url"),
               let url = item as? URL,
               !url.isFileURL {
                return url.absoluteString
            }
            if let item = try? await provider.loadItem(forTypeIdentifier: "public.url"),
               let data = item as? Data,
               let text = String(data: data, encoding: .utf8) {
                return text.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        guard provider.hasItemConformingToTypeIdentifier("public.plain-text") else {
            return nil
        }
        guard let item = try? await provider.loadItem(forTypeIdentifier: "public.plain-text") else {
            return nil
        }
        let text: String
        if let value = item as? String {
            text = value
        } else if let data = item as? Data, let value = String(data: data, encoding: .utf8) {
            text = value
        } else {
            return nil
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix("http") ? trimmed : nil
    }

    private func loadURL(from provider: NSItemProvider) async -> URL? {
        guard let item = try? await provider.loadItem(forTypeIdentifier: "public.item") else {
            return nil
        }
        return item as? URL
    }

    private func complete(delivered: Int, rejected: Int) {
        if delivered > 0 {
            statusLabel.text = "Added \(delivered) item(s) to IyanZign."
        } else if rejected > 0 {
            statusLabel.text = "That item cannot be added to IyanZign."
        } else {
            statusLabel.text = "Nothing was shared."
        }
        extensionContext?.completeRequest(returningItems: [], completionHandler: nil)
    }
}
