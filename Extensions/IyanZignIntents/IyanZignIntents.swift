//
//  IyanZignIntents.swift
//  IyanZignIntents
//
//  Shortcuts surface. Two intents expose the runtime to automation: signing a
//  package that is already in the shared container, and enabling just-in-time
//  compilation for an installed application.
//

import AppIntents
import IyanZignCore
import IyanZignShared

struct IZPackageSignIntent: AppIntent {
    static let title: LocalizedStringResource = "Sign a package"
    static let description = IntentDescription(
        "Signs a package from the shared container with the stored identity and profile."
    )
    static let openAppWhenRun = false

    @Parameter(title: "Package path")
    var packagePath: String

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let url = URL(fileURLWithPath: packagePath)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw IZIntentFailure.missingPackage
        }
        guard IZAppGroupStore.enqueue(
            IZPendingIntent(action: .sign, packagePath: url.path)
        ) else {
            throw IZIntentFailure.queueUnavailable
        }
        return .result(dialog: "Queued \(url.lastPathComponent) for signing.")
    }
}

struct IZEnableJITIntent: AppIntent {
    static let title: LocalizedStringResource = "Enable just-in-time compilation"
    static let description = IntentDescription(
        "Mounts the developer image and attaches the debug server for an installed application."
    )
    static let openAppWhenRun = true

    @Parameter(title: "Bundle identifier")
    var bundleIdentifier: String

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let target = IZJITTarget(
            device: IZJITDevice(udid: "current", name: "Paired device"),
            bundleIdentifier: bundleIdentifier
        )
        guard IZAppGroupStore.enqueue(
            IZPendingIntent(action: .enableJIT, bundleIdentifier: target.bundleIdentifier)
        ) else {
            throw IZIntentFailure.queueUnavailable
        }
        return .result(dialog: "Queued just-in-time compilation for \(target.bundleIdentifier).")
    }
}

struct IZInboxIntent: AppIntent {
    static let title: LocalizedStringResource = "Check the package inbox"
    static let description = IntentDescription(
        "Reports how many packages the share sheet left for IyanZign to install."
    )
    static let openAppWhenRun = true

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let waiting = IZAppGroupStore.inbox()
        let snapshot = IZAppGroupStore.read()
        switch (waiting.count, snapshot.hasData) {
        case (0, true):
            return .result(
                dialog: "Nothing is waiting. \(snapshot.applicationCount) \(snapshot.applicationLabel) are installed."
            )
        case (0, false):
            return .result(dialog: "Nothing is waiting and no library has been published yet.")
        case (let count, true):
            return .result(
                dialog: "\(count) package(s) waiting, with \(snapshot.applicationCount) already installed."
            )
        case (let count, false):
            return .result(dialog: "\(count) package(s) waiting in the inbox.")
        }
    }
}

struct IZShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: IZEnableJITIntent(),
            phrases: ["Enable JIT in \(.applicationName)"],
            shortTitle: "Enable JIT",
            systemImageName: "bolt.horizontal.circle"
        )
        AppShortcut(
            intent: IZInboxIntent(),
            phrases: [
                "Check the inbox in \(.applicationName)",
                "What is waiting in \(.applicationName)"
            ],
            shortTitle: "Check inbox",
            systemImageName: "tray.and.arrow.down"
        )
    }
}

enum IZIntentFailure: Error, CustomLocalizedStringResourceConvertible {
    case missingPackage
    case queueUnavailable

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .missingPackage:
            return "The package is not in the shared container."
        case .queueUnavailable:
            return "The shared container is unavailable. Open IyanZign once and try again."
        }
    }
}

struct IyanZignIntentsPackage: AppIntentsPackage {
    static var includedPackages: [any AppIntentsPackage.Type] {
        []
    }
}
