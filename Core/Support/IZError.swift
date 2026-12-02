//
//  IZError.swift
//  IyanZignCore
//
//  One failure type for every engine layer. Each case names the boundary that
//  rejected the operation so a caller can decide between retrying, prompting
//  for credentials, or reporting a defect.
//

import Foundation

/// Every error the core engine layers surface to the application.
public enum IZError: Error, Sendable, Equatable {
    /// A caller supplied a value the engine cannot act on.
    case invalidInput(String)
    /// The host platform does not expose the required capability.
    case unsupported(String)
    /// A socket, HTTP, or TLS conversation failed.
    case transport(String)
    /// A peer answered with something the protocol does not allow.
    case protocolViolation(String)
    /// An Apple ID, session, or certificate was rejected.
    case authentication(String)
    /// A developer account limit was reached.
    case quota(String)
    /// A signing, packaging, or verification step failed.
    case signing(String)
    /// A sandbox, bundle, or process operation failed.
    case runtime(String)
    /// A file could not be read, written, or replaced.
    case io(String)
    /// A required record, container, or resource is absent.
    case notFound(String)
}

extension IZError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .invalidInput(let detail): return "Invalid input: \(detail)"
        case .unsupported(let detail): return "Unsupported operation: \(detail)"
        case .transport(let detail): return "Transport failure: \(detail)"
        case .protocolViolation(let detail): return "Protocol violation: \(detail)"
        case .authentication(let detail): return "Authentication rejected: \(detail)"
        case .quota(let detail): return "Account limit reached: \(detail)"
        case .signing(let detail): return "Signing failure: \(detail)"
        case .runtime(let detail): return "Runtime failure: \(detail)"
        case .io(let detail): return "File operation failed: \(detail)"
        case .notFound(let detail): return "Not found: \(detail)"
        }
    }
}

extension IZError {
    /// Stable machine-readable code used by the application and by diagnostics.
    public var code: String {
        switch self {
        case .invalidInput: return "IZ-1001"
        case .unsupported: return "IZ-1002"
        case .transport: return "IZ-2001"
        case .protocolViolation: return "IZ-2002"
        case .authentication: return "IZ-2003"
        case .quota: return "IZ-2004"
        case .signing: return "IZ-3001"
        case .runtime: return "IZ-4001"
        case .io: return "IZ-5001"
        case .notFound: return "IZ-5002"
        }
    }

    /// Whether repeating the identical operation can plausibly succeed.
    public var isRetryable: Bool {
        switch self {
        case .transport, .protocolViolation, .quota: return true
        default: return false
        }
    }

    /// Whether the developer portal reported the weekly App ID limit.
    public var isWeeklyLimit: Bool {
        guard case .quota(let detail) = self else { return false }
        return detail.contains("9120") || detail.lowercased().contains("weekly")
    }

    /// Human-readable detail without the boundary prefix.
    public var detail: String {
        switch self {
        case .invalidInput(let value),
             .unsupported(let value),
             .transport(let value),
             .protocolViolation(let value),
             .authentication(let value),
             .quota(let value),
             .signing(let value),
             .runtime(let value),
             .io(let value),
             .notFound(let value):
            return value
        }
    }
}

extension IZError {
    /// Wrap a foreign error, keeping an existing `IZError` intact.
    public static func wrap(_ error: Error, as transform: (String) -> IZError) -> IZError {
        if let known = error as? IZError {
            return known
        }
        return transform(error.localizedDescription)
    }
}
