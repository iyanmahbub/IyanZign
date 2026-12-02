//
//  CoreModule.swift
//  IyanZignCore
//
//  Public identity of the framework. Every layer reports through this value so
//  a support report, a log line, and the widget can name the same build.
//

import Foundation

/// Namespace for the framework itself.
public enum IZCore {
    /// Module name as it appears in a crash report.
    public static let name = "IyanZignCore"
    /// Marketing version of the engine.
    public static let version = "0.1.0"
    /// Bundle identifier of the framework.
    public static let bundleIdentifier = "com.iyanzign.core"
    /// Modules compiled into the framework, in dependency order.
    public static let modules = [
        "Support",
        "Network",
        "Signer",
        "Runtime",
        "Tunnel",
        "JIT",
        "Backup"
    ]

    /// One-line description used by the interface and by diagnostics.
    public static var descriptor: String {
        "\(name) \(version) · \(modules.joined(separator: ", "))"
    }

    /// Whether the engine exposes the module named `module`.
    public static func includes(_ module: String) -> Bool {
        modules.contains { $0.caseInsensitiveCompare(module) == .orderedSame }
    }
}
