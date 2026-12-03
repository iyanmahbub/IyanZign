//
//  IZOperationsModels.swift
//  IyanZign
//
//  Values behind the Home command center: quick actions, signing queue entries,
//  download/install progress, signing presets, and the record that lets an
//  expiring application be renewed from its original package.
//

import Foundation

/// Home Screen quick actions declared by the application.
enum IZQuickAction: String, Sendable, Equatable {
    case importPackage
    case renewAll
    case activateJIT
    case startDrop
}

/// One stage of the unified install pipeline.
enum IZInstallStage: String, Sendable, Equatable, CaseIterable {
    case queued
    case downloading
    case signing
    case installing
    case ready
    case failed

    /// Short label used by the morphing install pill.
    var title: String {
        switch self {
        case .queued: return "Queued"
        case .downloading: return "Downloading"
        case .signing: return "Signing"
        case .installing: return "Installing"
        case .ready: return "Open"
        case .failed: return "Retry"
        }
    }

    /// Symbol used by the install pill.
    var symbolName: String {
        switch self {
        case .queued: return "clock"
        case .downloading: return "arrow.down.circle"
        case .signing: return "signature"
        case .installing: return "square.and.arrow.down"
        case .ready: return "arrow.up.forward.app"
        case .failed: return "exclamationmark.arrow.triangle.2.circlepath"
        }
    }

    /// Whether the stage is still doing work.
    var isActive: Bool {
        switch self {
        case .queued, .downloading, .signing, .installing:
            return true
        case .ready, .failed:
            return false
        }
    }
}


/// Lifecycle shared by background operations.
enum IZOperationPhase: String, Sendable, Equatable, CaseIterable {
    case idle
    case queued
    case running
    case succeeded
    case failed
    case cancelled

    var isTerminal: Bool {
        switch self {
        case .succeeded, .failed, .cancelled:
            return true
        case .idle, .queued, .running:
            return false
        }
    }

    var isActive: Bool {
        self == .queued || self == .running
    }
}

/// Observable progress of one package operation.
struct IZInstallOperation: Sendable, Equatable {
    var phase: IZOperationPhase = .idle
    var stage: IZInstallStage = .queued
    var progress: Double = 0
    var detail: String = ""
    var resultURL: URL?

    var isActive: Bool {
        phase.isActive
    }
}

/// One package waiting in the bulk signing tray.
struct IZSigningQueueItem: Identifiable, Sendable, Equatable {
    let id: UUID
    var packageURL: URL
    var displayName: String
    var stage: IZInstallStage
    var progress: Double
    var detail: String
    var configuration: IZPreFlightConfiguration

    init(
        id: UUID = UUID(),
        packageURL: URL,
        displayName: String? = nil,
        stage: IZInstallStage = .queued,
        progress: Double = 0,
        detail: String = "Waiting",
        configuration: IZPreFlightConfiguration = .standard
    ) {
        self.id = id
        self.packageURL = packageURL
        self.displayName = displayName ?? packageURL.deletingPathExtension().lastPathComponent
        self.stage = stage
        self.progress = progress
        self.detail = detail
        self.configuration = configuration
    }
}

/// A reusable signing configuration.
struct IZSigningPreset: Identifiable, Codable, Sendable, Equatable {
    let id: UUID
    var name: String
    var displayNameSuffix: String
    var bundleIdentifierPrefix: String
    var verifyRevocation: Bool
    var removeIncompatibleEntitlements: Bool
    var liquidGlassCompatibility: Bool

    init(
        id: UUID = UUID(),
        name: String,
        displayNameSuffix: String = "",
        bundleIdentifierPrefix: String = "",
        verifyRevocation: Bool = true,
        removeIncompatibleEntitlements: Bool = true,
        liquidGlassCompatibility: Bool = true
    ) {
        self.id = id
        self.name = name
        self.displayNameSuffix = displayNameSuffix
        self.bundleIdentifierPrefix = bundleIdentifierPrefix
        self.verifyRevocation = verifyRevocation
        self.removeIncompatibleEntitlements = removeIncompatibleEntitlements
        self.liquidGlassCompatibility = liquidGlassCompatibility
    }

    static let standard = IZSigningPreset(name: "Standard")
}

/// One injected artifact and the load behavior the user selected.
struct IZInjectionSelection: Identifiable, Codable, Sendable, Equatable {
    let id: UUID
    var path: String
    var weakLink: Bool
    var appExtensionOnly: Bool
    var extensionBundleIdentifiers: [String]

    init(
        id: UUID = UUID(),
        path: String,
        weakLink: Bool = false,
        appExtensionOnly: Bool = false,
        extensionBundleIdentifiers: [String] = []
    ) {
        self.id = id
        self.path = path
        self.weakLink = weakLink
        self.appExtensionOnly = appExtensionOnly
        self.extensionBundleIdentifiers = extensionBundleIdentifiers
    }

    var url: URL {
        URL(fileURLWithPath: path)
    }
}

/// Values applied to a package before it reaches the signer.
struct IZPreFlightConfiguration: Codable, Sendable, Equatable {
    var displayName: String
    var bundleIdentifier: String
    var version: String
    var buildNumber: String
    var bundleIdentifierPrefix: String
    var bundleIdentifierSuffix: String
    var removeWatchApps: Bool
    var removeExtensions: Bool
    var removeUnusedLanguages: Bool
    var enablesFilesSharing: Bool
    var liquidGlassCompatibility: Bool
    var removeIncompatibleEntitlements: Bool
    var iconPNGData: Data?
    var injections: [IZInjectionSelection]

    init(
        displayName: String = "",
        bundleIdentifier: String = "",
        version: String = "",
        buildNumber: String = "",
        bundleIdentifierPrefix: String = "",
        bundleIdentifierSuffix: String = "",
        removeWatchApps: Bool = false,
        removeExtensions: Bool = false,
        removeUnusedLanguages: Bool = false,
        enablesFilesSharing: Bool = false,
        liquidGlassCompatibility: Bool = true,
        removeIncompatibleEntitlements: Bool = true,
        iconPNGData: Data? = nil,
        injections: [IZInjectionSelection] = []
    ) {
        self.displayName = displayName
        self.bundleIdentifier = bundleIdentifier
        self.version = version
        self.buildNumber = buildNumber
        self.bundleIdentifierPrefix = bundleIdentifierPrefix
        self.bundleIdentifierSuffix = bundleIdentifierSuffix
        self.removeWatchApps = removeWatchApps
        self.removeExtensions = removeExtensions
        self.removeUnusedLanguages = removeUnusedLanguages
        self.enablesFilesSharing = enablesFilesSharing
        self.liquidGlassCompatibility = liquidGlassCompatibility
        self.removeIncompatibleEntitlements = removeIncompatibleEntitlements
        self.iconPNGData = iconPNGData
        self.injections = injections
    }

    static let standard = IZPreFlightConfiguration()
}

/// A package that was signed and installed, retained so renewal is a single tap.
struct IZSignedApplicationRecord: Identifiable, Codable, Sendable, Equatable {
    let id: UUID
    var displayName: String
    var bundleIdentifier: String
    var packagePath: String
    var signedAt: Date
    var expiresAt: Date?

    var isExpiringSoon: Bool {
        guard let expiresAt else { return false }
        return expiresAt.timeIntervalSinceNow <= 48 * 60 * 60
    }

    var isExpired: Bool {
        guard let expiresAt else { return false }
        return expiresAt <= Date()
    }
}

/// Result of resolving a pasted link.
enum IZDirectLinkResolution: Sendable, Equatable {
    case package(URL)
    case source(URL)
    case beta(URL)
    case unknown

    var url: URL? {
        switch self {
        case .package(let url), .source(let url), .beta(let url):
            return url
        case .unknown:
            return nil
        }
    }
}
