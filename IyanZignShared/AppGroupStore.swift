//
//  AppGroupStore.swift
//  IyanZignShared
//
//  Storage in the shared container. The application owns writes; every other
//  surface reads. Nothing here holds state, so the type stays safe to call from
//  any isolation domain.
//

import Foundation

/// Names of the App Group and the locations inside it.
public enum IZAppGroup {
    /// Group identifier declared by every target's entitlements.
    public static let identifier = "group.com.iyanzign.app"

    /// Shared container, when the entitlement is present.
    public static var containerURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier)
    }

    /// Whether the process can reach the shared container.
    public static var isAvailable: Bool {
        containerURL != nil
    }

    /// Defaults suite backed by the shared container.
    public static var defaults: UserDefaults? {
        UserDefaults(suiteName: identifier)
    }

    /// A directory inside the container, created on demand.
    public static func directory(_ name: String) -> URL? {
        guard let containerURL else { return nil }
        let url = containerURL.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

/// Reads and writes the shared snapshot and the share-sheet inbox.
public enum IZAppGroupStore {
    /// Defaults key that carries the encoded snapshot.
    public static let snapshotKey = "IZSharedSnapshot"
    /// Defaults key that carries the encoded inbox.
    public static let inboxKey = "IZSharedInbox"
    /// Defaults key that carries Shortcuts work the app must run.
    public static let intentQueueKey = "IZSharedIntentQueue"
    /// Directory that holds packages delivered by the share sheet.
    public static let inboxDirectoryName = "Inbox"

    /// Publish `snapshot` for the other processes.
    @discardableResult
    public static func publish(_ snapshot: IZSharedSnapshot) -> Bool {
        guard let defaults = IZAppGroup.defaults,
              let encoded = IZCodec.encode(snapshot) else {
            return false
        }
        defaults.set(encoded, forKey: snapshotKey)
        // Scalar mirrors keep older widget builds readable.
        defaults.set(snapshot.applicationCount, forKey: "IZRuntimeApplicationCount")
        defaults.set(snapshot.tunnelActive, forKey: "IZTunnelActive")
        return true
    }

    /// Read the snapshot, falling back to the scalar mirrors.
    public static func read() -> IZSharedSnapshot {
        guard let defaults = IZAppGroup.defaults else { return .empty }
        if let data = defaults.data(forKey: snapshotKey),
           let snapshot = IZCodec.decode(IZSharedSnapshot.self, from: data) {
            return snapshot
        }
        return IZSharedSnapshot(
            applicationCount: defaults.integer(forKey: "IZRuntimeApplicationCount"),
            tunnelActive: defaults.bool(forKey: "IZTunnelActive")
        )
    }

    /// Deliver `url` into the shared inbox and return the record describing it.
    public static func deposit(fileAt url: URL) throws -> IZSharedInboxItem {
        guard let destination = IZAppGroup.directory(inboxDirectoryName) else {
            throw IZSharedError.containerUnavailable
        }
        let target = destination.appendingPathComponent(url.lastPathComponent)
        if FileManager.default.fileExists(atPath: target.path) {
            try FileManager.default.removeItem(at: target)
        }
        try FileManager.default.copyItem(at: url, to: target)
        let item = IZSharedInboxItem(
            fileName: target.lastPathComponent,
            relativePath: "\(inboxDirectoryName)/\(target.lastPathComponent)"
        )
        append(item)
        return item
    }

    /// Deliver a shared web link into the inbox as a small text drop.
    ///
    /// A link is not a file, so it is written as an `.izlink` note and picked up
    /// by the same drain that handles shared packages.
    public static func deposit(link: String) throws -> IZSharedInboxItem {
        guard let destination = IZAppGroup.directory(inboxDirectoryName) else {
            throw IZSharedError.containerUnavailable
        }
        let name = "Shared-\(UUID().uuidString.prefix(8)).izlink"
        let target = destination.appendingPathComponent(name)
        do {
            try Data(link.utf8).write(to: target, options: .atomic)
        } catch {
            throw IZSharedError.copyFailed(name)
        }
        let item = IZSharedInboxItem(fileName: name, relativePath: "\(inboxDirectoryName)/\(name)")
        append(item)
        return item
    }

    /// Every package the share sheet has delivered, newest first.
    public static func inbox() -> [IZSharedInboxItem] {
        guard let defaults = IZAppGroup.defaults,
              let data = defaults.data(forKey: inboxKey),
              let items = IZCodec.decode([IZSharedInboxItem].self, from: data) else {
            return []
        }
        return items.sorted { $0.receivedAt > $1.receivedAt }
    }

    /// Remove every delivered package.
    public static func clearInbox() {
        guard let defaults = IZAppGroup.defaults else { return }
        for item in inbox() {
            if let containerURL = IZAppGroup.containerURL {
                try? FileManager.default.removeItem(at: containerURL.appendingPathComponent(item.relativePath))
            }
        }
        defaults.removeObject(forKey: inboxKey)
    }

    /// Queue an action for the app to execute on its next launch or activation.
    @discardableResult
    public static func enqueue(_ intent: IZPendingIntent) -> Bool {
        guard let defaults = IZAppGroup.defaults else {
            return false
        }
        var queue = pendingIntents()
        queue.append(intent)
        guard let encoded = IZCodec.encode(Array(queue.suffix(20))) else {
            return false
        }
        defaults.set(encoded, forKey: intentQueueKey)
        return true
    }

    /// Every action waiting for the app.
    public static func pendingIntents() -> [IZPendingIntent] {
        guard let defaults = IZAppGroup.defaults,
              let data = defaults.data(forKey: intentQueueKey),
              let queue = IZCodec.decode([IZPendingIntent].self, from: data) else {
            return []
        }
        return queue
    }

    /// Remove actions that the app completed.
    public static func clearIntents() {
        IZAppGroup.defaults?.removeObject(forKey: intentQueueKey)
    }

    private static func append(_ item: IZSharedInboxItem) {
        guard let defaults = IZAppGroup.defaults else { return }
        var items = inbox()
        items.insert(item, at: 0)
        guard let encoded = IZCodec.encode(Array(items.prefix(20))) else { return }
        defaults.set(encoded, forKey: inboxKey)
    }
}

/// Failures the shared layer reports to its callers.
public enum IZSharedError: Error, Sendable, Equatable {
    /// The App Group container is not reachable from this process.
    case containerUnavailable
    /// A delivered file could not be copied into the container.
    case copyFailed(String)
}

/// Date-stable codecs for the values in this module.
///
/// Encoders are built per call: a shared instance would be mutable state that
/// Swift 6 correctly refuses to let two isolation domains reach at once.
enum IZCodec {
    /// Encode `value` with ISO 8601 dates.
    static func encode<T: Encodable>(_ value: T) -> Data? {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try? encoder.encode(value)
    }

    /// Decode `type` from `data`, reading ISO 8601 dates.
    static func decode<T: Decodable>(_ type: T.Type, from data: Data) -> T? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(type, from: data)
    }
}
