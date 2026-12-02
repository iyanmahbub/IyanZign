//
//  IZAppIDQuotaManager.swift
//  IyanZignCore
//
//  Application identifier bookkeeping. A free Apple developer account may create
//  ten application identifiers per rolling week; asking for an eleventh is refused
//  with error 9120 and the whole account stays locked out until the oldest of the
//  ten leaves the window. The manager keeps a ledger, reuses a slot whose owner no
//  longer needs it, and reports the exact moment a new slot becomes available
//  instead of retrying blindly.
//

import Foundation

/// One application identifier the account owns.
public struct IZAppIDSlot: Codable, Sendable, Equatable {
    /// Server-side identifier used by the delete action.
    public var identifier: String
    /// Bundle identifier the slot currently signs.
    public var bundleIdentifier: String
    /// Display name shown in the developer portal.
    public var displayName: String
    /// When the slot was created, used for the rolling weekly window.
    public var createdAt: Date
    /// When the slot last signed or installed a package.
    public var lastUsedAt: Date

    public init(
        identifier: String,
        bundleIdentifier: String,
        displayName: String,
        createdAt: Date,
        lastUsedAt: Date
    ) {
        self.identifier = identifier
        self.bundleIdentifier = bundleIdentifier
        self.displayName = displayName
        self.createdAt = createdAt
        self.lastUsedAt = lastUsedAt
    }
}

/// Ledger of application identifier slots, persisted with the account vault.
public struct IZAppIDLedger: Codable, Sendable, Equatable {
    /// Every slot the account owns.
    public var slots: [IZAppIDSlot]
    /// When the ledger was last reconciled with the developer portal.
    public var lastSynchronized: Date?
    /// Moment the weekly limit stops blocking new slots, when known.
    public var lockedUntil: Date?

    public init(slots: [IZAppIDSlot] = [], lastSynchronized: Date? = nil, lockedUntil: Date? = nil) {
        self.slots = slots
        self.lastSynchronized = lastSynchronized
        self.lockedUntil = lockedUntil
    }
}

/// Allocates, recycles, and rotates application identifier slots.
public actor IZAppIDQuotaManager {
    /// Number of identifiers a free account may create per rolling week.
    public static let weeklyLimit = 10
    /// Length of the rolling window enforced by the developer portal.
    public static let window: TimeInterval = 7 * 24 * 60 * 60

    private let portal: IZDeveloperPortalClient
    private let ledgerURL: URL?
    private let now: @Sendable () -> Date
    private(set) var ledger: IZAppIDLedger

    /// Create a manager that stores its ledger at `ledgerURL` when one is given.
    public init(
        portal: IZDeveloperPortalClient,
        ledgerURL: URL? = nil,
        ledger: IZAppIDLedger = IZAppIDLedger(),
        clock: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.portal = portal
        self.ledgerURL = ledgerURL
        self.ledger = ledger
        self.now = clock
    }

    /// Reconcile the local ledger with the developer portal.
    public func synchronize() async throws {
        let remote = try await portal.listApplicationIdentifiers()
        var reconciled: [IZAppIDSlot] = []
        for entry in remote {
            if let existing = ledger.slots.first(where: { $0.identifier == entry.identifier }) {
                var updated = existing
                updated.bundleIdentifier = entry.bundleIdentifier
                updated.displayName = entry.name
                reconciled.append(updated)
            } else {
                reconciled.append(
                    IZAppIDSlot(
                        identifier: entry.identifier,
                        bundleIdentifier: entry.bundleIdentifier,
                        displayName: entry.name,
                        createdAt: now(),
                        lastUsedAt: now()
                    )
                )
            }
        }
        ledger.slots = reconciled
        ledger.lastSynchronized = now()
        try persist()
    }

    /// Return a usable slot for `bundleIdentifier`, recycling or creating one.
    ///
    /// - Parameter protectedBundleIdentifiers: identifiers that must keep their
    ///   slot, typically the applications currently installed on the device.
    public func allocate(
        bundleIdentifier: String,
        name: String,
        protectedBundleIdentifiers: Set<String> = []
    ) async throws -> IZAppIDSlot {
        if let existing = ledger.slots.first(where: { $0.bundleIdentifier == bundleIdentifier }) {
            var touched = existing
            touched.lastUsedAt = now()
            replace(touched)
            try persist()
            return touched
        }

        try await enforceLockoutIfNeeded()
        try await synchronizeIfStale()

        if weeklyCreations().count < Self.weeklyLimit {
            return try await create(bundleIdentifier: bundleIdentifier, name: name)
        }

        let recyclable = ledger.slots
            .filter { !protectedBundleIdentifiers.contains($0.bundleIdentifier) }
            .sorted { $0.lastUsedAt < $1.lastUsedAt }
        guard let oldest = recyclable.first else {
            throw IZError.quota(
                "every application identifier slot is in use; remove an application before adding another"
            )
        }
        IZDiagnostics.log(
            "recycling slot \(oldest.displayName) to make room for \(bundleIdentifier)",
            category: .network
        )
        do {
            try await portal.deleteApplicationIdentifier(identifier: oldest.identifier)
        } catch let error as IZError where error.detail.contains("9120") {
            try await recordWeeklyLockout()
            throw error
        }
        ledger.slots.removeAll { $0.identifier == oldest.identifier }
        try persist()
        return try await create(bundleIdentifier: bundleIdentifier, name: name)
    }

    /// Mark a slot as used so recycling prefers identifiers that are idle.
    public func markUsed(bundleIdentifier: String) throws {
        guard let index = ledger.slots.firstIndex(where: { $0.bundleIdentifier == bundleIdentifier }) else {
            return
        }
        ledger.slots[index].lastUsedAt = now()
        try persist()
    }

    /// Drop a slot after the application it signed was removed.
    public func release(bundleIdentifier: String, deleteRemotely: Bool = true) async throws {
        guard let slot = ledger.slots.first(where: { $0.bundleIdentifier == bundleIdentifier }) else {
            return
        }
        if deleteRemotely {
            try await portal.deleteApplicationIdentifier(identifier: slot.identifier)
        }
        ledger.slots.removeAll { $0.identifier == slot.identifier }
        try persist()
    }

    /// Slots created inside the current rolling window.
    public func weeklyCreations() -> [IZAppIDSlot] {
        let threshold = now().addingTimeInterval(-Self.window)
        return ledger.slots.filter { $0.createdAt > threshold }
    }

    /// Moment the weekly limit stops blocking new slots, when the ledger knows it.
    public var unlockDate: Date? {
        if let lockedUntil = ledger.lockedUntil, lockedUntil > now() {
            return lockedUntil
        }
        let creations = weeklyCreations()
        guard creations.count >= Self.weeklyLimit,
              let oldest = creations.map(\.createdAt).min() else {
            return nil
        }
        return oldest.addingTimeInterval(Self.window)
    }

    // MARK: - Private

    private func synchronizeIfStale() async throws {
        guard let last = ledger.lastSynchronized else {
            try await synchronize()
            return
        }
        if now().timeIntervalSince(last) > 300 {
            try await synchronize()
        }
    }

    private func create(bundleIdentifier: String, name: String) async throws -> IZAppIDSlot {
        let created: IZPortalApplicationIdentifier
        do {
            created = try await portal.addApplicationIdentifier(name: name, bundleIdentifier: bundleIdentifier)
        } catch let error as IZError where error isWeeklyLimit {
            try await recordWeeklyLockout()
            throw error
        }
        let slot = IZAppIDSlot(
            identifier: created.identifier,
            bundleIdentifier: bundleIdentifier,
            displayName: created.name,
            createdAt: now(),
            lastUsedAt: now()
        )
        ledger.slots.append(slot)
        ledger.lockedUntil = nil
        try persist()
        return slot
    }

    private func recordWeeklyLockout() async throws {
        let creations = weeklyCreations()
        if let oldest = creations.map(\.createdAt).min() {
            ledger.lockedUntil = oldest.addingTimeInterval(Self.window)
        } else {
            ledger.lockedUntil = now().addingTimeInterval(Self.window)
        }
        try persist()
    }

    private func enforceLockoutIfNeeded() async throws {
        if let lockedUntil = ledger.lockedUntil, lockedUntil > now() {
            throw IZError.quota(
                "the account is locked until \(lockedUntil.formatted(date: .abbreviated, time: .shortened)); "
                    + "an application identifier leaves the weekly window then"
            )
        }
        if ledger.lockedUntil != nil {
            ledger.lockedUntil = nil
        }
    }

    private func replace(_ slot: IZAppIDSlot) {
        guard let index = ledger.slots.firstIndex(where: { $0.identifier == slot.identifier }) else {
            return
        }
        ledger.slots[index] = slot
    }

    private func persist() throws {
        guard let ledgerURL else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            let data = try encoder.encode(ledger)
            try FileManager.default.createDirectory(
                at: ledgerURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try data.write(to: ledgerURL, options: .atomic)
        } catch {
            throw IZError.io("application identifier ledger could not be written: \(error.localizedDescription)")
        }
    }
}

private extension IZError {
    /// Whether the failure is the weekly application identifier limit.
    var isWeeklyLimit: Bool {
        detail.contains(String(IZDeveloperPortalErrorMapper.weeklyIdentifierLimit))
            || detail.contains("weekly")
    }
}
