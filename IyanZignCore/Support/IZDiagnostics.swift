//
//  IZDiagnostics.swift
//  IyanZignCore
//
//  Unified logging for every engine layer. Diagnostics never carry credentials,
//  certificate bytes, provisioning payloads, or pairing secrets: callers pass
//  already-redacted descriptions.
//

import Foundation
import OSLog

/// Structured, redaction-aware logging shared by every target.
public enum IZDiagnostics {
    /// The subsystem every log record is filed under.
    public static let subsystem = "com.iyanzign.core"

    /// Logical engine areas, mapped one-to-one onto `OSLog` categories.
    public enum Category: String, Sendable, CaseIterable {
        case network
        case signing
        case runtime
        case tunnel
        case jit
        case backup
        case application
    }

    private static let signposter = OSSignposter(subsystem: subsystem, category: "performance")

    /// Record a message at the default level.
    public static func log(_ message: String, category: Category) {
        Logger(subsystem: subsystem, category: category.rawValue).log("\(message, privacy: .public)")
    }

    /// Record a message that describes a recoverable problem.
    public static func warning(_ message: String, category: Category) {
        Logger(subsystem: subsystem, category: category.rawValue).warning("\(message, privacy: .public)")
    }

    /// Record a failure that the caller is about to surface.
    public static func failure(_ error: Error, category: Category) {
        let description = describe(error)
        Logger(subsystem: subsystem, category: category.rawValue).error("\(description, privacy: .public)")
    }

    /// Render an error as a single redacted line.
    public static func describe(_ error: Error) -> String {
        guard let known = error as? IZError else {
            return "unexpected failure: \(type(of: error))"
        }
        return "\(known.code) \(known.detail)"
    }

    /// Measure one asynchronous operation without retaining its payload.
    public static func measure<T>(
        _ name: StaticString,
        category: Category,
        operation: () async throws -> T
    ) async rethrows -> T {
        let state = signposter.beginInterval(name)
        defer { signposter.endInterval(name, state) }
        return try await operation()
    }
}
