//
//  ReleaseChannel.swift
//  IyanZign
//
//  Release train channels. Stable is the default, prerelease channels surface
//  beta and release-candidate builds, and development channels are intended
//  for local validation builds.
//

import Foundation

public enum IZReleaseChannel: String, CaseIterable, Codable, Identifiable, Sendable {
    case stable
    case beta
    case nightly
    case dev

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .stable:
            "Stable"
        case .beta:
            "Beta & RC"
        case .nightly:
            "Nightly"
        case .dev:
            "Development"
        }
    }

    public var detail: String {
        switch self {
        case .stable:
            "Production releases only. Recommended for everyday use."
        case .beta:
            "Includes beta and release-candidate builds before they reach Stable."
        case .nightly:
            "Daily snapshots with the newest changes and the highest risk."
        case .dev:
            "Local development builds."
        }
    }

    /// Whether a feed entry belongs to this channel.
    public func accepts(_ channel: String, version: String) -> Bool {
        switch self {
        case .stable:
            channel == "stable"
        case .beta:
            channel == "stable" || channel == "beta" || channel == "rc"
        case .nightly:
            !version.contains("dev")
        case .dev:
            true
        }
    }
}

/// Semantic version ordering for release channels. Build metadata is ignored
/// and a prerelease sorts before the matching release.
public struct IZSemanticVersion: Comparable, Sendable {
    public let major: Int
    public let minor: Int
    public let patch: Int
    public let prerelease: [String]

    public init?(_ raw: String) {
        let withoutBuild = raw.split(separator: "+", maxSplits: 1).first.map(String.init) ?? raw
        let pieces = withoutBuild.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        let core = pieces[0].split(separator: ".")
        guard core.count == 3,
              let major = Int(core[0]),
              let minor = Int(core[1]),
              let patch = Int(core[2]) else {
            return nil
        }
        self.major = major
        self.minor = minor
        self.patch = patch
        self.prerelease = pieces.count > 1 ? pieces[1].split(separator: ".").map(String.init) : []
    }

    public static func < (lhs: IZSemanticVersion, rhs: IZSemanticVersion) -> Bool {
        if (lhs.major, lhs.minor, lhs.patch) != (rhs.major, rhs.minor, rhs.patch) {
            return (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
        }
        if lhs.prerelease.isEmpty || rhs.prerelease.isEmpty {
            return !lhs.prerelease.isEmpty && rhs.prerelease.isEmpty
        }
        for (left, right) in zip(lhs.prerelease, rhs.prerelease) where left != right {
            if let leftNumber = Int(left), let rightNumber = Int(right) {
                return leftNumber < rightNumber
            }
            return left.localizedStandardCompare(right) == .orderedAscending
        }
        return lhs.prerelease.count < rhs.prerelease.count
    }
}
