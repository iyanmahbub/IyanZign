//
//  IZLocalHTTPServer.swift
//  IyanZign
//
//  A small local HTTP and WebDAV surface for the Wi-Fi drop folder and the
//  over-the-air manifest relay. It serves only the directory it is given, maps
//  URL paths without following traversal, and binds to the local network.
//

import Foundation
import Network
import Observation
#if os(iOS)
import UIKit
#endif

@MainActor
@Observable
final class IZLocalHTTPServer {
    private(set) var isRunning = false
    private(set) var port: UInt16 = 8080
    private(set) var lastError: String?

    private var listener: NWListener?
    private var root: URL

    init(root: URL = IZAppPaths.downloadsDirectory) {
        self.root = root
    }

    /// Base address a device on the same network can open.
    var baseURL: URL? {
        guard isRunning else {
            return nil
        }
        let host = Self.localIPv4Address() ?? "127.0.0.1"
        return URL(string: "http://\(host):\(port)")
    }

    /// Manifest address for a package named `package.ipa` in the served folder.
    var manifestURL: URL? {
        baseURL?.appendingPathComponent("manifest.plist")
    }

    func start(port: UInt16 = 8080) {
        stop()
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let parameters = NWParameters.tcp
            parameters.allowLocalEndpointReuse = true
            guard let endpoint = NWEndpoint.Port(rawValue: port) else {
                lastError = "Port \(port) is not usable."
                return
            }
            let listener = try NWListener(using: parameters, on: endpoint)
            self.listener = listener
            self.port = port
            listener.stateUpdateHandler = { [weak self] state in
                Task {
                    @MainActor in
                    guard let self else {
                        return
                    }
                    switch state {
                    case .ready:
                        self.isRunning = true
                        self.lastError = nil
                    case .failed(let error):
                        self.isRunning = false
                        self.lastError = error.localizedDescription
                    case .cancelled:
                        self.isRunning = false
                    default:
                        break
                    }
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                Task {
                    @MainActor in
                    self?.accept(connection)
                }
            }
            listener.start(queue: DispatchQueue.global(qos: .utility))
        } catch {
            isRunning = false
            lastError = error.localizedDescription
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        isRunning = false
    }

    func useRoot(_ directory: URL) {
        root = directory
        if isRunning {
            start(port: port)
        }
    }

    /// Write a manifest for `package` into the served directory.
    @discardableResult
    func writeManifest(
        package: URL,
        bundleIdentifier: String,
        version: String,
        title: String
    ) throws -> URL {
        let manifest: [String: Any] = [
            "items": [
                [
                    "assets": [
                        [
                            "kind": "software-package",
                            "url": baseURL?.appendingPathComponent(package.lastPathComponent).absoluteString
                                ?? package.absoluteString
                        ]
                    ],
                    "metadata": [
                        "bundle-identifier": bundleIdentifier,
                        "bundle-version": version,
                        "kind": "software",
                        "title": title
                    ]
                ]
            ]
        ]
        let data = try PropertyListSerialization.data(
            fromPropertyList: manifest,
            format: .xml,
            options: 0
        )
        let destination = root.appendingPathComponent("manifest.plist")
        try data.write(to: destination, options: .atomic)
        return destination
    }

    // MARK: - Connection handling

    private func accept(_ connection: NWConnection) {
        connection.start(queue: DispatchQueue.global(qos: .utility))
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, _, _ in
            guard let data else {
                connection.cancel()
                return
            }
            Task {
                @MainActor in
                self?.respond(to: data, on: connection)
            }
        }
    }

    private func respond(to data: Data, on connection: NWConnection) {
        guard let request = String(data: data.prefix(8192), encoding: .utf8) else {
            connection.cancel()
            return
        }
        let lines = request.components(separatedBy: "\r\n")
        let parts = lines.first?.split(separator: " ").map(String.init) ?? []
        guard parts.count >= 2 else {
            connection.cancel()
            return
        }
        let method = parts[0].uppercased()
        let rawPath = parts[1].components(separatedBy: "?").first ?? "/"
        let path = rawPath.removingPercentEncoding ?? rawPath
        let body = Data(request.components(separatedBy: "\r\n\r\n").dropFirst().joined(separator: "\r\n").utf8)

        switch method {
        case "GET", "HEAD":
            serve(path: path, headOnly: method == "HEAD", on: connection)
        case "PUT":
            guard let destination = safeURL(for: path) else {
                send(status: "403 Forbidden", body: Data("Forbidden".utf8), on: connection)
                return
            }
            do {
                try body.write(to: destination, options: .atomic)
                send(status: "201 Created", body: Data(), on: connection)
            } catch {
                send(status: "500 Internal Server Error", body: Data("Write failed".utf8), on: connection)
            }
        case "PROPFIND":
            let xml = """
                <?xml version="1.0" encoding="UTF-8"?>
                <multistatus xmlns="DAV:">
                  <response><href>\(path)</href><propstat><status>HTTP/1.1 200 OK</status></propstat></response>
                </multistatus>
                """
            send(
                status: "207 Multi-Status",
                contentType: "application/xml; charset=utf-8",
                body: Data(xml.utf8),
                on: connection
            )
        default:
            send(status: "405 Method Not Allowed", body: Data("Method not allowed".utf8), on: connection)
        }
    }

    private func serve(path: String, headOnly: Bool, on connection: NWConnection) {
        if path == "/" {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
            let links = names.sorted().map { name in
                "<li><a href=\"/\(name)\">\(name)</a></li>"
            }.joined()
            let html = "<html><body><h1>IyanZign Drop</h1><ul>\(links)</ul></body></html>"
            send(
                status: "200 OK",
                contentType: "text/html; charset=utf-8",
                body: headOnly ? Data() : Data(html.utf8),
                on: connection
            )
            return
        }
        guard let url = safeURL(for: path), FileManager.default.fileExists(atPath: url.path) else {
            send(status: "404 Not Found", body: Data("Not found".utf8), on: connection)
            return
        }
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else {
            send(status: "500 Internal Server Error", body: Data("Read failed".utf8), on: connection)
            return
        }
        let contentType = url.pathExtension.lowercased() == "plist"
            ? "application/xml"
            : "application/octet-stream"
        send(
            status: "200 OK",
            contentType: contentType,
            body: headOnly ? Data() : data,
            on: connection
        )
    }

    private func safeURL(for path: String) -> URL? {
        let name = (path as NSString).lastPathComponent
        guard !name.isEmpty, name != ".", name != ".." else {
            return nil
        }
        return root.appendingPathComponent(name)
    }

    private func send(
        status: String,
        contentType: String = "text/plain; charset=utf-8",
        body: Data,
        on connection: NWConnection
    ) {
        var header = "HTTP/1.1 \(status)\r\n"
        header += "Content-Type: \(contentType)\r\n"
        header += "Content-Length: \(body.count)\r\n"
        header += "Connection: close\r\n\r\n"
        var response = Data(header.utf8)
        response.append(body)
        connection.send(content: response, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private static func localIPv4Address() -> String? {
        var address: String?
        var interfaces: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&interfaces) == 0, let first = interfaces else {
            return nil
        }
        defer { freeifaddrs(interfaces) }
        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let interface = pointer.pointee
            guard interface.ifa_addr.pointee.sa_family == UInt8(AF_INET) else {
                continue
            }
            let name = String(cString: interface.ifa_name)
            guard name == "en0" || name == "en1" else {
                continue
            }
            var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            getnameinfo(
                interface.ifa_addr,
                socklen_t(interface.ifa_addr.pointee.sa_len),
                &hostname,
                socklen_t(hostname.count),
                nil,
                0,
                NI_NUMERICHOST
            )
            let length = hostname.firstIndex(of: 0) ?? hostname.count
            let bytes = hostname[..<length].map { UInt8(bitPattern: $0) }
            address = String(bytes: bytes, encoding: .utf8) ?? ""
        }
        return address
    }
}
