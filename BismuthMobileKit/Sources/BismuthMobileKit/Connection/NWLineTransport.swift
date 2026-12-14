import BismuthWire
import Foundation
import Network

/// `LineTransport` over a Network.framework TCP connection.
public final class NWLineTransport: LineTransport, @unchecked Sendable {
    public let lines: AsyncThrowingStream<Data, Error>
    private let sink: AsyncThrowingStream<Data, Error>.Continuation
    private let queue = DispatchQueue(label: "dev.bismuth.NWLineTransport")
    private let lock = NSLock()
    private var connection: NWConnection?
    /// Touched only on `queue`.
    private var framer = LineFramer()

    public struct ConnectionFailed: Error, Equatable { public init() {} }

    public init() {
        (lines, sink) = AsyncThrowingStream<Data, Error>.makeStream()
    }

    public func connect(host: String, port: UInt16) async throws {
        guard let port = NWEndpoint.Port(rawValue: port) else { throw ConnectionFailed() }
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.connectionTimeout = 5
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 30
        let connection = NWConnection(host: NWEndpoint.Host(host), port: port, using: NWParameters(tls: nil, tcp: tcp))
        lock.withLock { self.connection = connection }
        let once = Once()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                connection.stateUpdateHandler = { [weak self] state in
                    switch state {
                    case .ready:
                        once.run { continuation.resume() }
                    case .failed(let error), .waiting(let error):
                        // A phone off the tailnet sits in .waiting; fail fast so the next address can be tried.
                        once.run { continuation.resume(throwing: error) }
                        connection.cancel()
                    case .cancelled:
                        once.run { continuation.resume(throwing: ConnectionFailed()) }
                        self?.sink.finish()
                    default: break
                    }
                }
                connection.start(queue: queue)
            }
        } onCancel: {
            connection.cancel()
        }
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed(let error): self?.sink.finish(throwing: error)
            case .cancelled: self?.sink.finish()
            default: break
            }
        }
        receive(on: connection)
    }

    private func receive(on connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                do {
                    for line in try framer.append(data) { sink.yield(line) }
                } catch {
                    sink.finish(throwing: error)
                    connection.cancel()
                    return
                }
            }
            if let error {
                sink.finish(throwing: error)
            } else if isComplete {
                sink.finish()
                connection.cancel()
            } else {
                receive(on: connection)
            }
        }
    }

    public func send(_ line: Data) async throws {
        guard let connection = lock.withLock({ connection }) else { throw ConnectionFailed() }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: line, completion: .contentProcessed { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            })
        }
    }

    public func close() {
        lock.withLock { connection }?.cancel()
        sink.finish()
    }
}

/// Runs its block at most once, from any thread.
private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func run(_ block: () -> Void) {
        let first = lock.withLock { let was = done; done = true; return !was }
        if first { block() }
    }
}
