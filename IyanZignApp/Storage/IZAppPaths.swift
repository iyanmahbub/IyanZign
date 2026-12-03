//
//  IZAppPaths.swift
//  IyanZign
//
//  Locations the application uses. The paths come from the shared module so the
//  application, the widget, and the extensions resolve the same container.
//

import Foundation
import IyanZignShared

/// Locations the application uses.
enum IZAppPaths {
    /// App Group shared by the application and every extension.
    static var appGroup: String {
        IZAppGroup.identifier
    }

    /// Shared container, falling back to application support when the group is
    /// unavailable (a build without the entitlement still runs).
    static var containerRoot: URL {
        if let url = IZAppGroup.containerURL {
            return url
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("IyanZign", isDirectory: true)
    }

    /// Root of the virtual application runtime.
    static var runtimeRoot: URL {
        containerRoot.appendingPathComponent("VirtualRuntime", isDirectory: true)
    }

    /// Directory that holds exported archives.
    static var backupDirectory: URL {
        containerRoot.appendingPathComponent("Backups", isDirectory: true)
    }

    /// Directory that holds packages downloaded from a source.
    static var downloadsDirectory: URL {
        containerRoot.appendingPathComponent("Downloads", isDirectory: true)
    }

    /// Directory that holds files handed to the unified importer.
    static var importsDirectory: URL {
        containerRoot.appendingPathComponent("Imports", isDirectory: true)
    }

    /// Directory that holds reusable dynamic libraries and bundles.
    static var injectionVaultDirectory: URL {
        containerRoot.appendingPathComponent("InjectionVault", isDirectory: true)
    }

    /// Directory that holds packages delivered by the share sheet.
    static var inboxDirectory: URL {
        containerRoot.appendingPathComponent(IZAppGroupStore.inboxDirectoryName, isDirectory: true)
    }

    /// One-line description of where state lives.
    static var summary: String {
        if IZAppGroup.isAvailable {
            return "Ready. Shared container \(appGroup) is available."
        }
        return "Ready. Shared container is unavailable; state is kept locally."
    }

    /// Whether the shared container is present.
    static var sharesContainer: Bool {
        IZAppGroup.isAvailable
    }
}
