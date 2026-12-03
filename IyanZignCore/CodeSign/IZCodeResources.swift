//
//  IZCodeResources.swift
//  IyanZignCore
//
//  Resource sealing. A signature over the executable alone leaves icons,
//  property lists, frameworks, and localizations unguarded, so the bundle
//  records a digest of every enclosed file in the resource directory blob.
//

import CryptoKit
import Foundation

/// Builds the property list sealed into code-signature slot 3.
public enum IZCodeResources {
    /// Hash every file in `bundle` except its main executable and old seals.
    ///
    /// Nested code is signed first, so its final signature bytes are included in
    /// the enclosing bundle's seal. `_CodeSignature` directories never describe
    /// themselves.
    public static func build(
        bundle: URL,
        executable: String,
        algorithm: IZDigest.Algorithm = .sha256
    ) throws -> Data {
        let manager = FileManager.default
        let root = bundle.standardizedFileURL.path
        guard let enumerator = manager.enumerator(
            at: bundle,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: [],
            errorHandler: nil
        ) else {
            throw IZError.signing("bundle resources could not be enumerated")
        }
        var files: [String: Data] = [:]
        var modern: [String: [String: Any]] = [:]
        while let url = enumerator.nextObject() as? URL {
            let path = url.standardizedFileURL.path
            var relative = path.hasPrefix(root) ? String(path.dropFirst(root.count)) : path
            if relative.hasPrefix("/") {
                relative.removeFirst()
            }
            guard !relative.isEmpty, relative != executable else {
                continue
            }
            if relative == "_CodeSignature"
                || relative.hasPrefix("_CodeSignature/") {
                continue
            }
            let components = relative.split(separator: "/").map(String.init)
            if components.last == ".DS_Store" {
                continue
            }
            try record(
                url,
                relative: relative,
                algorithm: algorithm,
                manager: manager,
                files: &files,
                modern: &modern
            )
        }
        let plist: [String: Any] = [
            "files": files,
            "files2": modern,
            "rules": rules,
            "rules2": rules
        ]
        guard PropertyListSerialization.propertyList(plist, isValidFor: .xml) else {
            throw IZError.signing("resource seal is not a valid property list")
        }
        do {
            return try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        } catch {
            throw IZError.signing("resource seal could not be encoded")
        }
    }

    /// Hash one bundle entry into both the legacy and modern seal dictionaries.
    ///
    /// Symlinks are sealed by their target text, and anything that is not a
    /// regular file is skipped so directories never enter the manifest.
    private static func record(
        _ url: URL,
        relative: String,
        algorithm: IZDigest.Algorithm,
        manager: FileManager,
        files: inout [String: Data],
        modern: inout [String: [String: Any]]
    ) throws {
        let values = try url.resourceValues(
            forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .isDirectoryKey]
        )
        if values.isSymbolicLink == true {
            guard let target = try? manager.destinationOfSymbolicLink(atPath: url.path) else {
                return
            }
            let data = Data(target.utf8)
            files[relative] = Data(Insecure.SHA1.hash(data: data))
            modern[relative] = [
                "hash": Data(IZDigest.hash(data, algorithm: algorithm)),
                "symlink": target
            ]
            return
        }
        guard values.isRegularFile == true else {
            return
        }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw IZError.io("resource \(relative) could not be read")
        }
        files[relative] = Data(Insecure.SHA1.hash(data: data))
        modern[relative] = [
            "hash": Data(Insecure.SHA1.hash(data: data)),
            "hash2": IZDigest.hash(data, algorithm: algorithm)
        ]
    }


    private static var rules: [String: Any] {
        [
            "^.": true,
            "^.*": true,
            "^.*\\.dSYM($|/)": [
                "weight": 11
            ],
            "^(.*/)?\\.DS_Store$": [
                "omit": true,
                "weight": 2000
            ],
            "^(.*/)?\\.lproj(/|$": [
                "weight": 1000
            ],
            "^Base\\.lproj(/|$": [
                "weight": 1010
            ],
            "^embedded\\.mobileprovision$": [
                "weight": 20
            ],
            "^Info\\.plist$": [
                "weight": 20
            ],
            "^PkgInfo$": [
                "weight": 20
            ],
            "^version\\.plist$": [
                "weight": 20
            ]
        ]
    }
}
