//
//  IZAppPaths.swift
//  IyanZign
//
//  Shared locations. The application and the widget read the same App Group
//  container, so a value written by one is immediately visible to the other.
//

import Foundation
import IyanZignCore

/// Locations the application uses.
enum IZAppPaths {
    /// App Group shared by the application, the widget, and the intents runner.
    static let appGroup = "group.com.iyanzign.app"

    /// Shared container, falling back to application support when the group is
    /// unavailable (a build without the entitlement still runs).
    static var containerRoot: URL {
        if let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup) {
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

    /// One-line description of where state lives.
    static var summary: String {
        if FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup) != nil {
            return "Ready. Shared container \(appGroup) is available."
        }
        return "Ready. Shared container is unavailable; state is kept locally."
    }

    /// Whether the shared container is present.
    static var sharesContainer: Bool {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup) != nil
    }
}
