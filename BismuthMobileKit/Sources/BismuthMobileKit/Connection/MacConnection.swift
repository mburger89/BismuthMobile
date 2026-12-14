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

    /// One TCP connection and the requests waiting on it.
    @MainActor private final class Session {
        let transport: any LineTransport
        var reader: Task<Void, Never>?
        var established = false
        var pending: [Int: CheckedContinuation<RemoteReply, Error>] = [:]
        var timeouts: [Int: Task<Void, Never>] = [:]

        init(transport: any LineTransport) { self.transport = transport }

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
                clock: any Clock<Duration> = ContinuousClock()) {
        self.credentials = credentials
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
        var attempt = 0
        while !Task.isCancelled {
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
                    case .helloPhone(_, _, let macName, _):
                        guard !Task.isCancelled else { close(session); return }
                        establish(session, macName: macName)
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
            let delay = Self.backoff[min(attempt, Self.backoff.count - 1)]
            attempt += 1
            try? await clock.sleep(for: delay)
        }
    }

    public func disconnect() {
        connectTask?.cancel()
        connectTask = nil
        let sessions = [current, opening].compactMap { $0 }
        current = nil
        opening = nil
        for session in sessions { close(session) }
        state = credentials.load() == nil ? .notPaired : .unreachable(lastSeen: lastSeen)
    }

    // MARK: Requests

    public func request(_ request: RemoteRequest) async throws -> RemoteReply {
        guard let session = current, session.established else { throw ConnectionError.notConnected }
        return try await exchange(session, request)
    }

    private func exchange(_ session: Session, _ request: RemoteRequest) async throws -> RemoteReply {
        let id = nextID
        nextID += 1
        let line = try ClientMessage(id: id, request: request).encodedLine()
        let reply = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<RemoteReply, Error>) in
            session.pending[id] = continuation
            session.timeouts[id] = Task { [clock] in
                try? await clock.sleep(for: Self.requestTimeout)
                guard !Task.isCancelled else { return }
                session.resolve(id, .failure(.timeout))
            }
            Task {
                do { try await session.transport.send(line) } catch { session.resolve(id, .failure(.connectionLost)) }
            }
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

    private func establish(_ session: Session, macName: String) {
        session.established = true
        current = session
        state = .connected(macName: macName)
        lastSeen = Date()
        if hasBeenConnected { eventSink.yield(.fellBehind) }
        hasBeenConnected = true
    }

    private func close(_ session: Session) {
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
        session.transport.close()
        guard session === current else { return }
        current = nil
        lastSeen = Date()
        state = .unreachable(lastSeen: lastSeen)
        Task { await connect() }
    }
}
