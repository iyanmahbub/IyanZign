//
//  AutoRenewalCoordinator.swift
//  IyanZign
//
//  Owns release-channel selection, the renewal schedule, update discovery, and
//  the integrity gate applied to downloaded packages. The coordinator is the
//  single source of truth used by Settings and by automation surfaces.
//

import CryptoKit
import Foundation
import IyanZignCore
import Observation

struct IZIntegrityReport: Codable, Equatable, Sendable {
    let fileName: String
    let byteCount: Int64
    let sha256: String
    let expectedSHA256: String?
    let verifiedAt: Date

    var matches: Bool {
        guard let expectedSHA256, !expectedSHA256.isEmpty else {
            return false
        }
        return expectedSHA256.caseInsensitiveCompare(sha256) == .orderedSame
    }

    var summary: String {
        if let expectedSHA256, !expectedSHA256.isEmpty {
            return matches
                ? "The package matches the expected digest."
                : "The package does not match the expected digest. Do not install it."
        }
        return "Digest computed locally. Compare it with the published checksum."
    }
}

actor PackageIntegrityVerifier {
    private let chunkSize = 1024 * 1024

    func verify(fileURL: URL, expectedSHA256: String? = nil) async throws -> IZIntegrityReport {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer {
            try? handle.close()
        }
        var hasher = SHA256()
        var byteCount: Int64 = 0
        while true {
            let chunk = try handle.read(upToCount: chunkSize) ?? Data()
            if chunk.isEmpty {
                break
            }
            hasher.update(data: chunk)
            byteCount += Int64(chunk.count)
        }
        let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        let normalized = expectedSHA256?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        return IZIntegrityReport(
            fileName: fileURL.lastPathComponent,
            byteCount: byteCount,
            sha256: digest,
            expectedSHA256: normalized?.isEmpty == false ? normalized : nil,
            verifiedAt: Date()
        )
    }
}

@MainActor
@Observable
final class AutoRenewalCoordinator {
    var channel: IZReleaseChannel {
        didSet {
            defaults.set(channel.rawValue, forKey: Self.channelKey)
            refreshSchedule()
        }
    }

    var automaticallyRenews: Bool {
        didSet {
            defaults.set(automaticallyRenews, forKey: Self.renewsKey)
            refreshSchedule()
        }
    }

    var verifiesDownloads: Bool {
        didSet {
            defaults.set(verifiesDownloads, forKey: Self.verifiesKey)
        }
    }

    private(set) var nextRenewalDate: Date?
    private(set) var lastCheckedAt: Date?
    private(set) var latestVersion: String?
    private(set) var latestNotesURL: URL?
    private(set) var latestPackageURL: URL?
    private(set) var latestExpectedSHA256: String?
    private(set) var latestSize: Int64?
    private(set) var latestMinimumOS: String?
    private(set) var latestChannel: String?
    private(set) var statusMessage = "Select a channel to receive releases."
    private(set) var lastIntegrityReport: IZIntegrityReport?

    /// Catalog update rules, shared by Settings, Home, and background renewal.
    let updatePreferences = IZUpdatePreferences.shared

    private let defaults: UserDefaults
    private let verifier: PackageIntegrityVerifier
    private let session: URLSession
    private let feedURL: URL

    private static let channelKey = "IZReleaseChannel"
    private static let renewsKey = "IZAutomaticallyRenews"
    private static let verifiesKey = "IZVerifiesDownloads"
    private static let renewalInterval: TimeInterval = 7 * 24 * 60 * 60

    /// Next catalog check derived from the user's update schedule.
    var nextScheduledCatalogCheck: Date? {
        let reference = lastCheckedAt ?? Date()
        return reference.addingTimeInterval(updatePreferences.schedule.interval)
    }

    /// Whether the next renewal should happen ahead of the regular schedule.
    var shouldSelfHealRenewal: Bool {
        automaticallyRenews
    }

    init(
        defaults: UserDefaults = .standard,
        verifier: PackageIntegrityVerifier = PackageIntegrityVerifier(),
        session: URLSession = .shared,
        feedURL: URL = URL(
            string: "https://iyanmahbub.github.io/IyanZign/feeds/releases.json"
        ) ?? URL(fileURLWithPath: "/")
    ) {
        self.defaults = defaults
        self.verifier = verifier
        self.session = session
        self.feedURL = feedURL
        self.channel = IZReleaseChannel(rawValue: defaults.string(forKey: Self.channelKey) ?? "") ?? .stable
        self.automaticallyRenews = defaults.object(forKey: Self.renewsKey) as? Bool ?? true
        self.verifiesDownloads = defaults.object(forKey: Self.verifiesKey) as? Bool ?? true
        refreshSchedule()
    }

    var currentVersion: String {
        Bundle.main.infoDictionary?["IyanZignReleaseVersion"] as? String
            ?? Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
            ?? "1.0.0-beta.1"
    }

    var currentBuild: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
    }

    var updateAvailable: Bool {
        guard let latestVersion else {
            return false
        }
        guard let latest = IZSemanticVersion(latestVersion), let current = IZSemanticVersion(currentVersion) else {
            return latestVersion.compare(currentVersion, options: .numeric) == .orderedDescending
        }
        return latest > current
    }

    func refreshSchedule(from referenceDate: Date = Date()) {
        guard automaticallyRenews else {
            nextRenewalDate = nil
            return
        }
        nextRenewalDate = referenceDate.addingTimeInterval(Self.renewalInterval)
    }

    func checkForUpdates() async {
        statusMessage = "Checking the \(channel.title) channel…"
        do {
            let (data, response) = try await session.data(from: feedURL)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                statusMessage = "The release feed is unavailable right now."
                return
            }
            let feed = try JSONDecoder.izFeedDecoder.decode(IZReleaseFeed.self, from: data)
            let candidates = feed.releases.filter { channel.accepts($0.channel, version: $0.version) }
            guard let newest = candidates.max(by: { lhs, rhs in
                lhs.version.compare(rhs.version, options: .numeric) == .orderedAscending
            }) else {
                statusMessage = "No releases are available on the \(channel.title) channel yet."
                lastCheckedAt = Date()
                return
            }
            latestVersion = newest.version
            latestNotesURL = URL(string: newest.url)
            let package = newest.preferredPackage
            latestPackageURL = package.flatMap { URL(string: $0.url) }
            latestExpectedSHA256 = package?.sha256
            latestSize = package?.size
            latestMinimumOS = newest.minimumOS
            latestChannel = newest.channel
            lastCheckedAt = Date()
            statusMessage = updateAvailable
                ? "Version \(newest.version) is ready to install."
                : "IyanZign is up to date on the \(channel.title) channel."
        } catch {
            statusMessage = "Update check failed: \(error.localizedDescription)"
        }
    }

    /// Download the package that the release feed advertises, hash it with the
    /// same verifier the import path uses, and keep the report. The download is
    /// only retained when the digest matches the published value; a mismatch is
    /// deleted immediately so it can never reach the signer.
    @discardableResult
    func downloadAndVerifyLatestPackage() async -> IZIntegrityReport? {
        guard let latestPackageURL else {
            statusMessage = "No package is published on the \(channel.title) channel yet."
            return nil
        }
        statusMessage = "Downloading \(latestVersion ?? "the latest package")…"
        do {
            let (temporary, response) = try await session.download(from: latestPackageURL)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                statusMessage = "The package download was rejected by the release host."
                return nil
            }
            let report = try await verifier.verify(fileURL: temporary, expectedSHA256: latestExpectedSHA256)
            if report.expectedSHA256 != nil && !report.matches {
                try? FileManager.default.removeItem(at: temporary)
                lastIntegrityReport = report
                statusMessage = "The downloaded package does not match the published digest. It was deleted."
                return report
            }
            lastIntegrityReport = report
            statusMessage = report.matches
                ? "The downloaded package matches the published digest."
                : "The package digest was computed; the release does not publish a comparison value."
            return report
        } catch {
            statusMessage = "Package download failed: \(error.localizedDescription)"
            return nil
        }
    }

    func verifyPackage(at url: URL, expectedSHA256: String? = nil) async {
        let expected = expectedSHA256?.isEmpty == false ? expectedSHA256 : latestExpectedSHA256
        do {
            let report = try await verifier.verify(fileURL: url, expectedSHA256: expected)
            lastIntegrityReport = report
            if verifiesDownloads, report.expectedSHA256 != nil {
                statusMessage = report.matches
                    ? "Integrity verified for \(report.fileName)."
                    : "Integrity check failed for \(report.fileName)."
            } else {
                statusMessage = "Computed SHA-256 for \(report.fileName)."
            }
        } catch {
            statusMessage = "Could not read \(url.lastPathComponent): \(error.localizedDescription)"
        }
    }
}

struct IZReleaseFeed: Decodable, Sendable {
    let releases: [IZReleaseEntry]
}

struct IZReleaseEntry: Decodable, Sendable {
    let version: String
    let channel: String
    let url: String
    let assets: [IZReleaseAsset]?
    let minimumOS: String?
    let notes: String?

    var preferredPackage: IZReleaseAsset? {
        let packages = assets ?? []
        return packages.first { $0.name.hasSuffix(".ipa") }
            ?? packages.first { $0.name.hasSuffix(".dmg") }
            ?? packages.first { $0.name.hasSuffix(".zip") }
    }
}

struct IZReleaseAsset: Decodable, Sendable {
    let name: String
    let size: Int64?
    let url: String
    let sha256: String?
}

extension JSONDecoder {
    static var izFeedDecoder: JSONDecoder {
        JSONDecoder()
    }
}
