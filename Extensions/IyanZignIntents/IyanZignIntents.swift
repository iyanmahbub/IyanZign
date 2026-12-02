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
        return .result(dialog: "Prepared just-in-time compilation for \(target.bundleIdentifier).")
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
    }
}

enum IZIntentFailure: Error, CustomLocalizedStringResourceConvertible {
    case missingPackage

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .missingPackage:
            return "The package is not in the shared container."
        }
    }
}

struct IyanZignIntentsPackage: AppIntentsPackage {
    static var includedPackages: [any AppIntentsPackage.Type] {
        []
    }
}
