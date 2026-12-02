//
//  IZSocket.swift
//  IyanZignCore
//
//  Byte-stream socket over the Network framework. The device link speaks raw
//  binary and TLS sessions to a local daemon, so the engine needs exact-length
//  reads with one shared, bounded buffer. All mutable state sits behind a lock;
//  the class is a reference type because the framework callbacks and the
//  awaiting tasks must observe the same buffer.
//

import Foundation
import Network
import Security

/// A connected byte stream with exact-length reads.
public final class IZSocket: @unchecked Sendable {
    /// Remote host, either a dotted address or a local endpoint name.
    public let host: String
    /// Remote port.
    public let port: UInt16

    private let parameters: NWParameters
    private let queue = DispatchQueue(label: "com.iyanzign.core.socket")
    private let lock = NSLock()

    private var connection: NWConnection?
    private var inbox = Data()
    private var failure: Error?
    private var openWaiter: CheckedContinuation<Void, Error>?
    private var readWaiter: CheckedContinuation<Void, Error>?
    private var isReading = false
    private var isClosed = false

    /// Create an unconnected stream.
    public init(host: String, port: UInt16, useTLS: Bool = false, identity: SecIdentity? = nil) throws {
        guard !host.isEmpty else {
            throw IZError.invalidInput("socket host is empty")
        }
        guard port != 0 else {
            throw IZError.invalidInput("socket port is zero")
        }
        self.host = host
        self.port = port
        let configuration = useTLS ? NWParameters.tls : NWParameters.tcp
        configuration.allowLocalEndpointReuse = true
        configuration.includePeerToPeer = false
        if useTLS, let identity, let securityIdentity = sec_identity_create(identity) {
            let tlsOptions = NWProtocolTLS.Options()
            sec_protocol_options_set_local_identity(tlsOptions.securityProtocolOptions, securityIdentity)
            configuration.defaultProtocolStack.applicationProtocols.insert(tlsOptions, at: 0)
        }
        self.parameters = configuration
    }

    /// Bytes that have been received but not yet returned to a caller.
    public var bufferedByteCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return inbox.count
    }

    /// Open the connection and wait until the transport is ready.
    public func open() async throws {
        guard let endpointPort = NWEndpoint.Port(rawValue: port) else {
            throw IZError.invalidInput("port \(port) cannot be represented")
        }
        let connection = NWConnection(host: NWEndpoint.Host(host), port: endpointPort, using: parameters)
        connection.stateUpdateHandler = { [weak self] state in
            self?.handle(state: state)
        }
        if let failure = lock.withLock({ failure }) {
            throw failure
        }
        lock.withLock { self.connection = connection }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let recorded: IZError? = lock.withLock {
                guard let failure else {
                    openWaiter = continuation
                    return nil
                }
                return failure
            }
            if let recorded {
                continuation.resume(throwing: recorded)
                return
            }
            connection.start(queue: queue)
        }
    }

    /// Write every byte of the buffer.
    public func send(_ data: Data) async throws {
        let connection = try activeConnection()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if let error {
                    continuation.resume(throwing: IZError.transport("write failed: \(error.localizedDescription)"))
                } else {
                    continuation.resume()
                }
            })
        }
    }

    /// Read exactly `count` bytes.
    public func receive(exactly count: Int) async throws -> Data {
        guard count >= 0 else {
            throw IZError.invalidInput("negative read length \(count)")
        }
        if count == 0 {
            return Data()
        }
        while true {
            let outcome = lock.withLock { () -> (Data?, IZError?) in
                if inbox.count >= count {
                    let slice = Data(inbox.prefix(count))
                    inbox.removeFirst(count)
                    return (slice, nil)
                }
                return (nil, failure)
            }
            if let slice = outcome.0 {
                return slice
            }
            if let recordedFailure = outcome.1 {
                throw recordedFailure
            }
            try await awaitData()
        }
    }

    /// Read whatever is buffered, waiting for at least one byte.
    public func receiveChunk() async throws -> Data {
        while true {
            let outcome = lock.withLock { () -> (Data?, IZError?) in
                if !inbox.isEmpty {
                    let drained = inbox
                    inbox.removeAll(keepingCapacity: true)
                    return (drained, nil)
                }
                return (nil, failure)
            }
            if let drained = outcome.0 {
                return drained
            }
            if let recordedFailure = outcome.1 {
                throw recordedFailure
            }
            try await awaitData()
        }
    }

    /// Close the stream and release every waiter.
    public func close() {
        lock.lock()
        isClosed = true
        if failure == nil {
            failure = IZError.transport("connection closed")
        }
        let recorded = failure
        let connection = self.connection
        self.connection = nil
        let openContinuation = openWaiter
        openWaiter = nil
        let readContinuation = readWaiter
        readWaiter = nil
        lock.unlock()
        if let recorded {
            openContinuation?.resume(throwing: recorded)
            readContinuation?.resume(throwing: recorded)
        } else {
            openContinuation?.resume()
            readContinuation?.resume()
        }
        connection?.cancel()
    }

    // MARK: - Private

    private func activeConnection() throws -> NWConnection {
        lock.lock()
        defer { lock.unlock() }
        guard let connection, failure == nil else {
            throw failure ?? IZError.transport("connection to \(host):\(port) is not open")
        }
        return connection
    }

    private func handle(state: NWConnection.State) {
        switch state {
        case .ready:
            lock.lock()
            let opener = openWaiter
            openWaiter = nil
            lock.unlock()
            opener?.resume()
        case .waiting(let error):
            IZDiagnostics.warning(
                "socket waiting on \(host):\(port): \(error.localizedDescription)",
                category: .network
            )
        case .failed(let error):
            finish(with: IZError.transport("connection failed: \(error.localizedDescription)"))
        case .cancelled:
            finish(with: IZError.transport("connection cancelled"))
        default:
            break
        }
    }

    private func finish(with error: Error) {
        lock.lock()
        if failure == nil {
            failure = error
        }
        let recorded = failure
        let opener = openWaiter
        openWaiter = nil
        let reader = readWaiter
        readWaiter = nil
        lock.unlock()
        opener?.resume(throwing: error)
        if let recorded {
            reader?.resume(throwing: recorded)
        } else {
            reader?.resume()
        }
    }

    private func awaitData() async throws {
        try await withCheckedThrowingContinuation { (pending: CheckedContinuation<Void, Error>) in
            let outcome: (IZError?, Bool) = lock.withLock {
                if let failure {
                    return (failure, false)
                }
                if !inbox.isEmpty || isClosed {
                    return (nil, true)
                }
                readWaiter = pending
                startReadLocked()
                return (nil, false)
            }
            if let recorded = outcome.0 {
                pending.resume(throwing: recorded)
                return
            }
            if outcome.1 {
                pending.resume()
                return
            }
        }
    }

    /// Schedule one framework read. Called with the lock held.
    private func startReadLocked() {
        guard !isReading, let connection else { return }
        isReading = true
        let limit = 65_536
        connection.receive(minimumIncompleteLength: 1, maximumLength: limit) { [weak self] data, _, isComplete, error in
            self?.handleReceive(data: data, isComplete: isComplete, error: error)
        }
    }

    private func handleReceive(data: Data?, isComplete: Bool, error: Error?) {
        lock.lock()
        isReading = false
        if let data, !data.isEmpty {
            inbox.append(data)
        }
        if let error, failure == nil {
            failure = IZError.transport("read failed: \(error.localizedDescription)")
        }
        if isComplete, failure == nil {
            failure = IZError.transport("connection closed by peer")
        }
        let recorded = failure
        let waiter = readWaiter
        readWaiter = nil
        lock.unlock()
        if let recorded {
            waiter?.resume(throwing: recorded)
        } else {
            waiter?.resume()
        }
    }
}
