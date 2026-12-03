//
//  SelfHealingService.swift
//  IyanZign
//
//  Executes a self-heal plan through the same signing queue every other
//  signature uses. Nothing here duplicates signing work: the service only
//  decides what must be re-signed, enqueues a cached package, or schedules a
//  redownload when the original package is no longer on the device.
//

import Foundation
import IyanZignCore

/// The parts of the app model the healing pass needs. Keeping the surface small
/// makes the decision testable without a running application.
@MainActor
protocol SelfHealHost: AnyObject {
    var signedRecords: [IZSignedApplicationRecord] { get }
    var catalog: IZCatalog { get }
    var statusMessage: String { get set }
    func enqueueForRenewal(package: URL, displayName: String) -> Bool
    func runSigningQueue() async
    func installFallback(_ offer: IZCatalogVersionOffer) async -> Bool
}

@MainActor
@Observable
final class SelfHealingService {
    let coordinator: SelfHealingCoordinator

    init(coordinator: SelfHealingCoordinator = SelfHealingCoordinator()) {
        self.coordinator = coordinator
    }

    /// Runs one healing pass.
    ///
    /// - Returns: the number of repaired applications.
    @discardableResult
    func heal(
        credentials: IZCredentialModel,
        host: SelfHealHost
    ) async -> Int {
        guard coordinator.isEnabled, !coordinator.isRunning else { return 0 }
        let plans = coordinator.plans(
            certificate: credentials.certificate,
            profile: credentials.profile,
            revocation: credentials.revocationState,
            records: host.signedRecords,
            catalog: host.catalog
        )
        guard !plans.isEmpty else {
            coordinator.finishPass()
            return 0
        }
        coordinator.beginPass(plans)
        var repaired = 0
        for plan in plans {
            if !credentials.hasCertificate {
                coordinator.record(.failed("No signing identity is stored."), for: plan)
                continue
            }
            if let package = plan.cachedPackage,
               host.enqueueForRenewal(package: package, displayName: plan.displayName) {
                await host.runSigningQueue()
                coordinator.record(.repaired, for: plan)
                repaired += 1
                continue
            }
            if let offer = plan.fallbackOffer, await host.installFallback(offer) {
                coordinator.record(.repaired, for: plan)
                repaired += 1
            } else {
                coordinator.record(
                    .failed(
                        plan.cachedPackage == nil
                            ? "The original package is gone and the release is no longer in the catalog."
                            : "The package could not be queued for renewal."
                    ),
                    for: plan
                )
            }
        }
        coordinator.finishPass()
        host.statusMessage = repaired == 0
            ? "Self-heal finished with nothing repaired."
            : "Self-heal re-signed \(repaired) application(s)."
        return repaired
    }
}

// MARK: - App model conformance

extension IZAppModel: SelfHealHost {
    /// The conformance requirement is named `catalog`, which would shadow the
    /// type inside this extension. Typealiasing it here keeps `IZCatalog`
    /// resolvable in every signature that follows.
    typealias Catalog = IZCatalog

    var catalog: IZCatalog {
        // The merged catalog lives in the catalog model; the app model keeps
        // the last fetched copy for background work so healing never touches
        // the network just to decide what to repair.
        sharedCatalog
    }

    func enqueueForRenewal(package: URL, displayName: String) -> Bool {
        guard FileManager.default.fileExists(atPath: package.path) else { return false }
        guard !signingQueue.contains(where: { $0.packageURL == package }) else { return true }
        signingQueue.append(
            IZSigningQueueItem(
                packageURL: package,
                displayName: displayName,
                detail: "Self-heal"
            )
        )
        return true
    }

    func runSigningQueue() async {
        await processSigningQueue()
    }

    func installFallback(_ offer: IZCatalogVersionOffer) async -> Bool {
        guard let entry = sharedCatalog.entries.first(where: {
            $0.app.bundleIdentifier?.lowercased() == offer.app.bundleIdentifier?.lowercased()
        }) else {
            return false
        }
        startInstall(entry: entry, offer: offer)
        // Installation runs through the operation queue; wait for the specific
        // operation to settle so the healing pass reports a truthful outcome.
        let key = Self.operationKey(for: offer)
        var latest = operation(for: key)
        while latest.phase.isActive {
            try? await Task.sleep(for: .milliseconds(250))
            latest = operation(for: key)
        }
        return latest.phase == .succeeded
    }
}
