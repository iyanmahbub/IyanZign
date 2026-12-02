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
            guard let url = await loadURL(from: provider) else {
                rejected += 1
                continue
            }
            do {
                _ = try IZAppGroupStore.deposit(fileAt: url)
                delivered += 1
            } catch {
                rejected += 1
            }
        }
        complete(delivered: delivered, rejected: rejected)
    }

    private func loadURL(from provider: NSItemProvider) async -> URL? {
        guard let item = try? await provider.loadItem(forTypeIdentifier: "public.item") else {
            return nil
        }
        return item as? URL
    }

    private func complete(delivered: Int, rejected: Int) {
        if delivered > 0 {
            statusLabel.text = "Added \(delivered) package(s) to IyanZign."
        } else if rejected > 0 {
            statusLabel.text = "That item cannot be added to IyanZign."
        } else {
            statusLabel.text = "Nothing was shared."
        }
        extensionContext?.completeRequest(returningItems: [], completionHandler: nil)
    }
}
