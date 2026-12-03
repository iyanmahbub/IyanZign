//
//  IZUpdatePreferences.swift
//  IyanZign
//
//  Update policy for catalog applications. A global schedule is combined with
//  per-source and per-application switches, Wi-Fi/night install windows, and
//  per-version holds so an automatic pass never surprises the user.
//

import Foundation
import Network
import Observation

/// How often the catalog may look for updates.
enum IZUpdateSchedule: String, Codable, CaseIterable, Identifiable, Sendable {
    case hourly
    case everySixHours
    case everyTwelveHours
    case daily

    var id: String { rawValue }

    var title: String {
        switch self {
        case .hourly: return "Hourly"
        case .everySixHours: return "Every 6 hours"
        case .everyTwelveHours: return "Every 12 hours"
        case .daily: return "Daily"
        }
    }

    var interval: TimeInterval {
        switch self {
        case .hourly: return 60 * 60
        case .everySixHours: return 6 * 60 * 60
        case .everyTwelveHours: return 12 * 60 * 60
        case .daily: return 24 * 60 * 60
        }
    }
}

/// One finished update, retained for the recently-updated shelf.
struct IZRecentUpdate: Codable, Identifiable, Sendable, Equatable {
    let id: UUID
    let bundleIdentifier: String
    let displayName: String
    let fromVersion: String
    let toVersion: String
    let completedAt: Date

    init(
        id: UUID = UUID(),
        bundleIdentifier: String,
        displayName: String,
        fromVersion: String,
        toVersion: String,
        completedAt: Date = Date()
    ) {
        self.id = id
        self.bundleIdentifier = bundleIdentifier
        self.displayName = displayName
        self.fromVersion = fromVersion
        self.toVersion = toVersion
        self.completedAt = completedAt
    }
}

/// Reachability snapshot used to keep automatic installs off cellular links.
final class IZNetworkReachability: @unchecked Sendable {
    static let shared = IZNetworkReachability()

    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "com.iyanzign.app.reachability")
    private let lock = NSLock()
    private var expensive = false
    private var available = true

    private init() {
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else {
                return
            }
            self.lock.lock()
            self.expensive = path.isExpensive
            self.available = path.status == .satisfied
            self.lock.unlock()
        }
        monitor.start(queue: queue)
    }

    var isOnWiFi: Bool {
        lock.lock()
        defer { lock.unlock() }
        return available && !expensive
    }
}

/// Persisted update rules.
@MainActor
@Observable
final class IZUpdatePreferences {
    var automaticallyChecks: Bool {
        didSet { persist() }
    }

    var schedule: IZUpdateSchedule {
        didSet { persist() }
    }

    var wifiOnly: Bool {
        didSet { persist() }
    }

    var nightInstallsOnly: Bool {
        didSet { persist() }
    }

    var nightStartHour: Int {
        didSet { persist() }
    }

    var nightEndHour: Int {
        didSet { persist() }
    }

    private(set) var sourceRules: [String: Bool]
    private(set) var applicationRules: [String: Bool]
    private(set) var skippedVersions: [String: [String]]
    private(set) var heldApplications: Set<String>
    private(set) var recentUpdates: [IZRecentUpdate]

    private let defaults: UserDefaults
    private let reachability: IZNetworkReachability
    private static let storageKey = "IZUpdatePreferences"

    /// Process-wide policy so the app model, coordinator, and Settings never
    /// disagree about a hold or skipped version.
    static let shared = IZUpdatePreferences()

    init(defaults: UserDefaults = .standard, reachability: IZNetworkReachability = .shared) {
        self.defaults = defaults
        self.reachability = reachability
        let stored = Self.load(defaults)
        automaticallyChecks = stored?.automaticallyChecks ?? true
        schedule = stored?.schedule ?? .everySixHours
        wifiOnly = stored?.wifiOnly ?? true
        nightInstallsOnly = stored?.nightInstallsOnly ?? false
        nightStartHour = stored?.nightStartHour ?? 1
        nightEndHour = stored?.nightEndHour ?? 5
        sourceRules = stored?.sourceRules ?? [:]
        applicationRules = stored?.applicationRules ?? [:]
        skippedVersions = stored?.skippedVersions ?? [:]
        heldApplications = Set(stored?.heldApplications ?? [])
        recentUpdates = stored?.recentUpdates ?? []
    }

    func isSourceEnabled(_ sourceID: String) -> Bool {
        sourceRules[sourceID] ?? true
    }

    func isApplicationEnabled(_ bundleIdentifier: String) -> Bool {
        let key = bundleIdentifier.lowercased()
        guard !heldApplications.contains(key) else {
            return false
        }
        return applicationRules[key] ?? true
    }

    func setSource(_ sourceID: String, enabled: Bool) {
        sourceRules[sourceID] = enabled
        persist()
    }

    func setApplication(_ bundleIdentifier: String, enabled: Bool) {
        applicationRules[bundleIdentifier.lowercased()] = enabled
        persist()
    }

    func hold(_ bundleIdentifier: String) {
        heldApplications.insert(bundleIdentifier.lowercased())
        persist()
    }

    func resume(_ bundleIdentifier: String) {
        heldApplications.remove(bundleIdentifier.lowercased())
        persist()
    }

    func skip(version: String, for bundleIdentifier: String) {
        let key = bundleIdentifier.lowercased()
        skippedVersions[key, default: []].append(version)
        persist()
    }

    func clearSkipped(for bundleIdentifier: String) {
        skippedVersions[bundleIdentifier.lowercased()] = nil
        persist()
    }

    func isSkipped(version: String, bundleIdentifier: String) -> Bool {
        skippedVersions[bundleIdentifier.lowercased()]?.contains(version) == true
    }

    func permitsAutomaticInstall(at date: Date = Date()) -> Bool {
        guard automaticallyChecks else {
            return false
        }
        if wifiOnly, !reachability.isOnWiFi {
            return false
        }
        guard nightInstallsOnly else {
            return true
        }
        let hour = Calendar.current.component(.hour, from: date)
        if nightStartHour <= nightEndHour {
            return hour >= nightStartHour && hour < nightEndHour
        }
        return hour >= nightStartHour || hour < nightEndHour
    }

    func record(
        bundleIdentifier: String,
        displayName: String,
        from oldVersion: String,
        to newVersion: String
    ) {
        recentUpdates.insert(
            IZRecentUpdate(
                bundleIdentifier: bundleIdentifier,
                displayName: displayName,
                fromVersion: oldVersion,
                toVersion: newVersion
            ),
            at: 0
        )
        recentUpdates = Array(recentUpdates.prefix(30))
        persist()
    }

    func clearRecent() {
        recentUpdates.removeAll()
        persist()
    }

    private struct Snapshot: Codable {
        var automaticallyChecks: Bool
        var schedule: IZUpdateSchedule
        var wifiOnly: Bool
        var nightInstallsOnly: Bool
        var nightStartHour: Int
        var nightEndHour: Int
        var sourceRules: [String: Bool]
        var applicationRules: [String: Bool]
        var skippedVersions: [String: [String]]
        var heldApplications: [String]
        var recentUpdates: [IZRecentUpdate]
    }

    private static func load(_ defaults: UserDefaults) -> Snapshot? {
        guard let data = defaults.data(forKey: storageKey) else {
            return nil
        }
        return try? JSONDecoder().decode(Snapshot.self, from: data)
    }

    private func persist() {
        let snapshot = Snapshot(
            automaticallyChecks: automaticallyChecks,
            schedule: schedule,
            wifiOnly: wifiOnly,
            nightInstallsOnly: nightInstallsOnly,
            nightStartHour: nightStartHour,
            nightEndHour: nightEndHour,
            sourceRules: sourceRules,
            applicationRules: applicationRules,
            skippedVersions: skippedVersions,
            heldApplications: Array(heldApplications).sorted(),
            recentUpdates: recentUpdates
        )
        guard let data = try? JSONEncoder().encode(snapshot) else {
            return
        }
        defaults.set(data, forKey: Self.storageKey)
    }
}
