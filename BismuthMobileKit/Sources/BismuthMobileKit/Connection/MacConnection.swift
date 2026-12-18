import BismuthWire
import Foundation
import Observation

public enum ConnectionState: Equatable, Sendable {
    case notPaired
    case connecting
    case connected(macName: String)
    case unreachable(lastSeen: Date?)
    case updateNeeded(phone: Bool)
}

public enum ConnectionError: Error, Equatable, Sendable {
    case notConnected
    case timeout
    case connectionLost
    case unreachable
    /// The Mac answered with a reply this build does not know (a newer Mac).
    case unrecognisedReply
    case refused(String)
    case updateNeeded(phone: Bool)
}

extension ConnectionError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .notConnected: "Not connected to your Mac."
        case .timeout: "Your Mac did not answer in time."
        case .connectionLost: "The connection to your Mac was lost."
        case .unreachable: "Could not reach your Mac."
        case .unrecognisedReply: "Your Mac answered in a way this version of Bismuth does not understand. Update the app."
        case .refused(let text): text
        case .updateNeeded(let phone): phone ? "Update Bismuth on your iPhone." : "Update Bismuth on your Mac."
        }
    }
}

/// The phone's link to Bismuth on the Mac: pairing, greeting, request/reply matching, events and reconnecting.
@Observable @MainActor
public final class MacConnection {
    public private(set) var state: ConnectionState
    /// The Mac's slash commands from its greeting; empty until the first connect after pairing.
    public private(set) var commands: [RemoteCommandInfo] = []
    /// The protocol version agreed with the Mac on the current connection (2 until a greeting says otherwise).
    public private(set) var negotiatedVersion = 2

    /// Events the Mac pushes. Unknown events are dropped. After a reconnect `.fellBehind` is yielded once: the
    /// caller should re-attach and replace what it shows from the fresh snapshot.
    @ObservationIgnored public let events: AsyncStream<RemoteEvent>

    static let backoff: [Duration] = [.seconds(1), .seconds(2), .seconds(4), .seconds(8), .seconds(15)]
    static let requestTimeout: Duration = .seconds(20)

    @ObservationIgnored private let credentials: any CredentialStore
    @ObservationIgnored private let makeTransport: () -> any LineTransport
    @ObservationIgnored private let clock: any Clock<Duration>
    @ObservationIgnored private let eventSink: AsyncStream<RemoteEvent>.Continuation
    @ObservationIgnored private var current: Session?
    @ObservationIgnored private var opening: Session?
    @ObservationIgnored private var connectTask: Task<Void, Never>?
    @ObservationIgnored private var nextID = 1
    @ObservationIgnored private var lastSeen: Date?
    @ObservationIgnored private var hasBeenConnected = false
    /// How long a connection must stay up before the reconnect backoff starts over.
    @ObservationIgnored private let stableAfter: Duration
    /// Where the next wait sits in `backoff`; survives quick drops and starts over once a connection has stayed up.
    @ObservationIgnored private var backoffIndex = 0
    /// Set when a connection dropped before it was stable: the next attempt waits its backoff first.
    @ObservationIgnored private var waitBeforeConnecting = false
    @ObservationIgnored private var establishedAt: ContinuousClock.Instant?

    /// One TCP connection and the requests waiting on it.
    @MainActor private final class Session {
        let transport: any LineTransport
        var reader: Task<Void, Never>?
        var established = false
        var pending: [Int: CheckedContinuation<RemoteReply, Error>] = [:]
        var timeouts: [Int: Task<Void, Never>] = [:]
        /// Every send goes through this one queue, so lines leave in the order they were asked for.
        private let outbox: AsyncStream<(id: Int, line: Data)>.Continuation
        private var sender: Task<Void, Never>?

        init(transport: any LineTransport) {
            self.transport = transport
            let (stream, continuation) = AsyncStream<(id: Int, line: Data)>.makeStream(bufferingPolicy: .unbounded)
            outbox = continuation
            sender = Task { [weak self] in
                for await item in stream {
                    do { try await transport.send(item.line) } catch { self?.resolve(item.id, .failure(.connectionLost)) }
                }
            }
        }

        func enqueue(_ id: Int, _ line: Data) { outbox.yield((id, line)) }

        func stopSending() { outbox.finish() }

        func resolve(_ id: Int, _ result: Result<RemoteReply, ConnectionError>) {
            timeouts.removeValue(forKey: id)?.cancel()
            pending.removeValue(forKey: id)?.resume(with: result)
        }

        func failAll(_ error: ConnectionError) {
            for id in Array(pending.keys) { resolve(id, .failure(error)) }
        }
    }

    public init(credentials: any CredentialStore,
                transport: @escaping () -> any LineTransport = { NWLineTransport() },
                clock: any Clock<Duration> = ContinuousClock(),
                stableAfter: Duration = .seconds(10)) {
        self.credentials = credentials
        self.stableAfter = stableAfter
        self.makeTransport = transport
        self.clock = clock
        (events, eventSink) = AsyncStream<RemoteEvent>.makeStream(bufferingPolicy: .unbounded)
        state = credentials.load() == nil ? .notPaired : .connecting
    }

    // MARK: Pairing and connecting

    public func pair(with invite: PairingInvite, device: PhoneDeviceInfo) async throws {
        disconnect()
        switch RemoteProtocol.negotiate(phone: RemoteProtocol.phoneVersions, mac: invite.minVersion...invite.maxVersion) {
        case .success: break
        case .failure(let gap):
            let phone = gap == .updatePhone
            state = .updateNeeded(phone: phone)
            throw ConnectionError.updateNeeded(phone: phone)
        }
        state = .connecting
        let session: Session
        do {
            session = try await openSession(to: invite)
        } catch {
            restoreStateAfterFailedPairing()
            throw error
        }
        opening = session
        defer { if opening === session { opening = nil } }
        let reply: RemoteReply
        do {
            reply = try await exchange(session, .pair(code: invite.code, device: device,
                                                      minVersion: RemoteProtocol.phoneVersions.lowerBound,
                                                      maxVersion: RemoteProtocol.phoneVersions.upperBound))
        } catch {
            close(session)
            restoreStateAfterFailedPairing()
            throw error
        }
        switch reply {
        case .paired(let deviceID, let key, let macName):
            if case .success(let version) = RemoteProtocol.negotiate(phone: RemoteProtocol.phoneVersions, mac: invite.minVersion...invite.maxVersion) {
                negotiatedVersion = version
            }
            do {
                try credentials.save(PhoneCredentials(deviceID: deviceID, key: key, macName: macName, invite: invite))
            } catch {
                close(session)
                restoreStateAfterFailedPairing()
                throw error
            }
            establish(session, macName: macName)
        case .versionMismatch(let updatePhone):
            close(session)
            state = .updateNeeded(phone: updatePhone)
            throw ConnectionError.updateNeeded(phone: updatePhone)
        case .refused(let text):
            close(session)
            restoreStateAfterFailedPairing()
            throw ConnectionError.refused(text)
        default:
            close(session)
            restoreStateAfterFailedPairing()
            throw ConnectionError.unrecognisedReply
        }
    }

    private func restoreStateAfterFailedPairing() {
        state = credentials.load() == nil ? .notPaired : .unreachable(lastSeen: lastSeen)
    }

    /// Connects with the stored credentials. Returns once connected, or when there is nothing more to try (not paired,
    /// an update needed, or `disconnect()`); an unreachable Mac is retried with backoff until then.
    public func connect() async {
        if let connectTask {
            await connectTask.value
            return
        }
        let task = Task { await self.runConnect() }
        connectTask = task
        await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
        if connectTask == task { connectTask = nil }
    }

    private func runConnect() async {
        guard let creds = credentials.load() else { state = .notPaired; return }
        while !Task.isCancelled {
            if waitBeforeConnecting {
                waitBeforeConnecting = false
                state = .unreachable(lastSeen: lastSeen)
                await waitBackoff()
                if Task.isCancelled { return }
            }
            if case .unreachable = state {} else { state = .connecting }
            do {
                let session = try await openSession(to: creds.invite)
                opening = session
                defer { if opening === session { opening = nil } }
                do {
                    let reply = try await exchange(session, .helloPhone(
                        deviceID: creds.deviceID, key: creds.key,
                        minVersion: RemoteProtocol.phoneVersions.lowerBound,
                        maxVersion: RemoteProtocol.phoneVersions.upperBound))
                    switch reply {
                    case .helloPhone(let version, _, let macName, let commands):
                        guard !Task.isCancelled else { close(session); return }
                        negotiatedVersion = version
                        establish(session, macName: macName, commands: commands)
                        return
                    case .refused:
                        close(session)
                        try? credentials.clear()
                        state = .notPaired
                        return
                    case .versionMismatch(let updatePhone):
                        close(session)
                        state = .updateNeeded(phone: updatePhone)
                        return
                    default:
                        close(session)
                    }
                } catch {
                    close(session)
                }
            } catch {}
            if Task.isCancelled { return }
            state = .unreachable(lastSeen: lastSeen)
            await waitBackoff()
        }
    }

    private func waitBackoff() async {
        let delay = Self.backoff[min(backoffIndex, Self.backoff.count - 1)]
        backoffIndex += 1
        try? await clock.sleep(for: delay)
    }

    public func disconnect() {
        connectTask?.cancel()
        connectTask = nil
        backoffIndex = 0
        waitBeforeConnecting = false
        let sessions = [current, opening].compactMap { $0 }
        current = nil
        opening = nil
        for session in sessions { close(session) }
        state = credentials.load() == nil ? .notPaired : .unreachable(lastSeen: lastSeen)
    }

    /// How long unpairing waits for the Mac to confirm that it forgot this phone.
    static let forgetTimeout: Duration = .seconds(3)

    /// Forgets the paired Mac: asks it to forget this phone (best effort, when connected), deletes the credentials, drops the
    /// connection and clears everything cached from the Mac. Everything local is cleared even when the Mac cannot be reached
    /// or the credentials cannot be deleted (which is then thrown).
    public func unpair(clearing cache: OfflineCache) async throws {
        if let session = current, session.established {
            _ = try? await exchange(session, .forgetThisPhone, timeout: Self.forgetTimeout)
        }
        defer {
            disconnect()
            cache.clear()
            state = .notPaired
        }
        try credentials.clear()
    }

    // MARK: Requests

    public func request(_ request: RemoteRequest) async throws -> RemoteReply {
        guard let session = current, session.established else { throw ConnectionError.notConnected }
        return try await exchange(session, request, timeout: Self.requestTimeout)
    }

    private func exchange(_ session: Session, _ request: RemoteRequest, timeout: Duration = MacConnection.requestTimeout) async throws -> RemoteReply {
        let id = nextID
        nextID += 1
        let line = try ClientMessage(id: id, request: request).encodedLine()
        let reply = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<RemoteReply, Error>) in
            session.pending[id] = continuation
            session.timeouts[id] = Task { [clock] in
                try? await clock.sleep(for: timeout)
                guard !Task.isCancelled else { return }
                session.resolve(id, .failure(.timeout))
            }
            session.enqueue(id, line)
        }
        if reply == .unknown { throw ConnectionError.unrecognisedReply }
        return reply
    }

    // MARK: Sessions

    /// Tries each address of the invite, then its host, until one accepts the connection.
    private func openSession(to invite: PairingInvite) async throws -> Session {
        var hosts: [String] = []
        for host in invite.addresses + [invite.host] where !host.isEmpty && !hosts.contains(host) { hosts.append(host) }
        for host in hosts {
            if Task.isCancelled { throw CancellationError() }
            let transport = makeTransport()
            do {
                try await transport.connect(host: host, port: invite.port)
            } catch {
                transport.close()
                continue
            }
            let session = Session(transport: transport)
            session.reader = Task { [weak self] in
                do {
                    for try await line in transport.lines { self?.handle(line, from: session) }
                } catch {}
                self?.ended(session)
            }
            return session
        }
        throw ConnectionError.unreachable
    }

    private func establish(_ session: Session, macName: String, commands: [RemoteCommandInfo] = []) {
        if !commands.isEmpty { self.commands = commands }
        session.established = true
        current = session
        state = .connected(macName: macName)
        lastSeen = Date()
        establishedAt = ContinuousClock.now
        if hasBeenConnected { eventSink.yield(.fellBehind) }
        hasBeenConnected = true
    }

    private func close(_ session: Session) {
        session.stopSending()
        session.transport.close()
        session.failAll(.connectionLost)
    }

    private func handle(_ line: Data, from session: Session) {
        guard let message = try? RemoteProtocol.makeDecoder().decode(ServerMessage.self, from: line) else { return }
        switch message {
        case .reply(let id, let reply): session.resolve(id, .success(reply))
        case .event(let event): if event != .unknown { eventSink.yield(event) }
        }
    }

    /// The transport's stream finished: the connection dropped, or we closed it.
    private func ended(_ session: Session) {
        session.failAll(.connectionLost)
        session.stopSending()
        session.transport.close()
        guard session === current else { return }
        current = nil
        if let establishedAt, ContinuousClock.now - establishedAt >= stableAfter {
            backoffIndex = 0
        } else {
            waitBeforeConnecting = true
        }
        lastSeen = Date()
        state = .unreachable(lastSeen: lastSeen)
        Task { await connect() }
    }
}
