//
//  IZStorageBudget.swift
//  IyanZignCore
//
//  Free-space checks before a download, extraction, or signature can exhaust
//  the volume. Callers state how many bytes they need and receive an actionable
//  error instead of a truncated package.
//

import Foundation

/// Available capacity measured for important user-initiated work.
public struct IZStorageBudget: Sendable, Equatable {
    /// Bytes currently available for important work.
    public let availableBytes: Int64
    /// Bytes the operation reserved.
    public let requiredBytes: Int64

    /// Whether the volume can satisfy the reservation.
    public var isSufficient: Bool {
        availableBytes >= requiredBytes
    }

    /// Measure the volume that contains `url`.
    public init(at url: URL, requiredBytes: Int64) throws {
        let values = try url.resourceValues(forKeys: [
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey
        ])
        let important = values.volumeAvailableCapacityForImportantUsage
        let ordinary = values.volumeAvailableCapacity.map { Int64($0) }
        self.availableBytes = important ?? ordinary ?? 0
        self.requiredBytes = max(0, requiredBytes)
    }

    /// Throw an actionable error when the reservation cannot be met.
    public func validate() throws {
        guard isSufficient else {
            let formatter = ByteCountFormatter()
            formatter.countStyle = .file
            let available = formatter.string(fromByteCount: availableBytes)
            let required = formatter.string(fromByteCount: requiredBytes)
            throw IZError.io(
                "not enough free storage: \(available) available, \(required) required"
            )
        }
    }

    /// Convert a file size into a conservative working reservation.
    public static func reservation(forPackageBytes bytes: Int64, multiplier: Int64 = 3) -> Int64 {
        let minimum: Int64 = 128 * 1024 * 1024
        let working = max(minimum, bytes)
        let (result, overflow) = working.multipliedReportingOverflow(by: multiplier)
        return overflow ? Int64.max : result
    }
}
