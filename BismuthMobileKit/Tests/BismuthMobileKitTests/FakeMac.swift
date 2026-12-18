import BismuthWire
import Foundation
import Network

/// A Bismuth Mac on loopback: speaks the phone side of the protocol from scripted answers.
final class FakeMac: @unchecked Sendable {
    enum Answer { case reply(RemoteReply), hold, silent }

    let key = "test-key"
    let deviceID = UUID()
    let macName = "Test Mac"
    let code = "123456"
    var commands: [RemoteCommandInfo] = []
    /// When set, the handshake is answered with `.versionMismatch(updatePhone:)`.
    var versionGap: Bool? { get { lock.withLock { _versionGap } } set { lock.withLock { _versionGap = newValue } } }
    /// The protocol version the greeting reports; 2 unless a test says otherwise.
    var helloVersion: Int { get { lock.withLock { _helloVersion } } set { lock.withLock { _helloVersion = newValue } } }
    /// Answers every request after the handshake.
    var answer: @Sendable (ClientMessage) -> Answer {
        get { lock.withLock { _answer } }
        set { lock.withLock { _answer = newValue } }
    }

    private final class Peer: @unchecked Sendable {
        let connection: NWConnection
        var framer = LineFramer()
        var greeted = false
        init(_ connection: NWConnection) { self.connection = connection }
    }

    private let lock = NSLock()
    private let queue = DispatchQueue(label: "FakeMac")
    private var listener: NWListener?
    private var peers: [Peer] = []
    private var _received: [ClientMessage] = []
    private var _versionGap: Bool?
    private var _helloVersion = 2
    private var _answer: @Sendable (ClientMessage) -> Answer = { _ in .reply(.ok) }
    private(set) var port: UInt16 = 0

    var received: [ClientMessage] { lock.withLock { _received } }
    var helloCount: Int { received.filter { if case .helloPhone = $0.request { true } else { false } }.count }

    static func start() async throws -> FakeMac {
        let mac = FakeMac()
        try await mac.listen()
        return mac
    }

    private func listen() async throws {
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        let listener = try NWListener(using: parameters, on: .any)
        listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
        let ready = ReadyOnce()
        port = try await withCheckedThrowingContinuation { continuation in
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready: ready.fire { continuation.resume(returning: listener.port?.rawValue ?? 0) }
                case .failed(let error): ready.fire { continuation.resume(throwing: error) }
                default: break
                }
            }
            listener.start(queue: queue)
        }
        self.listener = listener
    }

    func stop() {
        listener?.cancel()
        dropAll()
    }

    /// Closes every open connection, as if the Mac went away.
    func dropAll() {
        let all = lock.withLock { let all = peers; peers = []; return all }
        for peer in all { peer.connection.cancel() }
    }

    func send(event: RemoteEvent) { sendLine(try! ServerMessage.event(event).encodedLine()) }

    func sendRaw(_ text: String) { sendLine(Data((text + "\n").utf8)) }

    /// Answers a request that was held, by id.
    func reply(to id: Int, _ reply: RemoteReply) { sendLine(try! ServerMessage.reply(id: id, reply).encodedLine()) }

    private func sendLine(_ line: Data) {
        let all = lock.withLock { peers }
        for peer in all { peer.connection.send(content: line, completion: .contentProcessed { _ in }) }
    }

    private func accept(_ connection: NWConnection) {
        let peer = Peer(connection)
        lock.withLock { peers.append(peer) }
        connection.start(queue: queue)
        receive(peer)
    }

    private func receive(_ peer: Peer) {
        peer.connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data, let lines = try? peer.framer.append(data) {
                for line in lines { self.handle(line, from: peer) }
            }
            if error == nil && !isComplete { self.receive(peer) }
        }
    }

    private func handle(_ line: Data, from peer: Peer) {
        guard let message = try? RemoteProtocol.makeDecoder().decode(ClientMessage.self, from: line) else { return }
        lock.withLock { _received.append(message) }
        if !peer.greeted { handshake(message, from: peer); return }
        switch answer(message) {
        case .reply(let reply): write(.reply(id: message.id, reply), to: peer)
        case .hold, .silent: break
        }
    }

    private func handshake(_ message: ClientMessage, from peer: Peer) {
        if let updatePhone = versionGap {
            write(.reply(id: message.id, .versionMismatch(updatePhone: updatePhone)), to: peer)
            return
        }
        switch message.request {
        case .pair(let code, _, _, _):
            if code == self.code {
                peer.greeted = true
                write(.reply(id: message.id, .paired(deviceID: deviceID, key: key, macName: macName)), to: peer)
            } else {
                write(.reply(id: message.id, .refused("That code isn't right.")), to: peer)
            }
        case .helloPhone(_, let key, _, _):
            if key == self.key {
                peer.greeted = true
                write(.reply(id: message.id, .helloPhone(version: helloVersion, appVersion: "1.0", macName: macName, commands: commands)), to: peer)
            } else {
                write(.reply(id: message.id, .refused("This phone isn't paired.")), to: peer, thenClose: true)
            }
        default:
            write(.reply(id: message.id, .refused("Say hello first.")), to: peer)
        }
    }

    private func write(_ message: ServerMessage, to peer: Peer, thenClose: Bool = false) {
        let line = try! message.encodedLine()
        peer.connection.send(content: line, completion: .contentProcessed { _ in
            if thenClose { peer.connection.cancel() }
        })
    }
}

/// Runs its block once, from any thread.
final class ReadyOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var fired = false
    func fire(_ block: () -> Void) {
        let first = lock.withLock { let was = fired; fired = true; return !was }
        if first { block() }
    }
}
