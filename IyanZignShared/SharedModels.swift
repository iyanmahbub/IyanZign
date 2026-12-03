//
//  SharedModels.swift
//  IyanZignShared
//
//  Values that cross a process boundary. The application writes them into the
//  App Group container; the widget, the intents runner, and the share sheet read
//  the same record, so every surface reports the same state.
//

import Foundation

/// State shared between the application and its extensions.
public struct IZSharedSnapshot: Codable, Sendable, Equatable {
    /// Installed applications known to the runtime.
    public var applicationCount: Int
    /// Whether the loopback tunnel reports an active connection.
    public var tunnelActive: Bool
    /// Human-readable name of the paired device, when one is known.
    public var deviceName: String?
    /// Moment the snapshot was written.
    public var updatedAt: Date

    /// An empty snapshot, used before the application writes one.
    public static let empty = IZSharedSnapshot(
        applicationCount: 0,
        tunnelActive: false,
        deviceName: nil,
        updatedAt: Date(timeIntervalSince1970: 0)
    )

    public init(
        applicationCount: Int,
        tunnelActive: Bool,
        deviceName: String? = nil,
        updatedAt: Date = Date()
    ) {
        self.applicationCount = applicationCount
        self.tunnelActive = tunnelActive
        self.deviceName = deviceName
        self.updatedAt = updatedAt
    }

    /// Whether the record carries data from a running application.
    public var hasData: Bool {
        updatedAt.timeIntervalSince1970 > 0
    }

    /// Plural-aware label for the widget.
    public var applicationLabel: String {
        applicationCount == 1 ? "application" : "applications"
    }
}

/// A package the share sheet handed to the application.
public struct IZSharedInboxItem: Codable, Sendable, Equatable, Identifiable {
    /// Stable identifier of the drop.
    public var id: UUID
    /// File name as it arrived.
    public var fileName: String
    /// Location inside the App Group container.
    public var relativePath: String
    /// Moment the item arrived.
    public var receivedAt: Date

    public init(
        id: UUID = UUID(),
        fileName: String,
        relativePath: String,
        receivedAt: Date = Date()
    ) {
        self.id = id
        self.fileName = fileName
        self.relativePath = relativePath
        self.receivedAt = receivedAt
    }
}

/// Work a Shortcuts or Share Sheet surface asked the app to perform.
public struct IZPendingIntent: Codable, Identifiable, Sendable, Equatable, Hashable {
    /// Action the app must run.
    public enum Action: String, Codable, Sendable {
        case sign
        case enableJIT
        case checkUpdates
        case refreshSources
    }

    /// Stable operation identity.
    public let id: UUID
    /// Requested action.
    public let action: Action
    /// Package path for signing.
    public let packagePath: String?
    /// Bundle identifier for JIT.
    public let bundleIdentifier: String?

    public init(
        id: UUID = UUID(),
        action: Action,
        packagePath: String? = nil,
        bundleIdentifier: String? = nil
    ) {
        self.id = id
        self.action = action
        self.packagePath = packagePath
        self.bundleIdentifier = bundleIdentifier
    }
}
