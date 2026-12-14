import BismuthWire
import Foundation
import Testing
@testable import BismuthMobileKit

/// Instant clock for backoff tests: records every sleep and returns after a real millisecond.
final class RecordingClock: Clock, @unchecked Sendable {
    struct Instant: InstantProtocol {
        var offset: Duration
        func advanced(by duration: Duration) -> Instant { Instant(offset: offset + duration) }
        func duration(to other: Instant) -> Duration { other.offset - offset }
        static func < (a: Instant, b: Instant) -> Bool { a.offset < b.offset }
    }
    private let lock = NSLock()
    private var _sleeps: [Duration] = []
    var sleeps: [Duration] { lock.withLock { _sleeps } }
    var now: Instant { Instant(offset: .zero) }
    var minimumResolution: Duration { .nanoseconds(1) }
    func sleep(until deadline: Instant, tolerance: Duration?) async throws {
        lock.withLock { _sleeps.append(deadline.offset) }
        try await Task.sleep(for: .milliseconds(1))
    }
}

/// Request timeouts wait until `fireTimeouts()`; every other sleep (backoff) returns after a real millisecond and is recorded.
final class GatedClock: Clock, @unchecked Sendable {
    typealias Instant = RecordingClock.Instant
    private let lock = NSLock()
    private var _sleeps: [Duration] = []
    private var fire = false
    var sleeps: [Duration] { lock.withLock { _sleeps } }
    var now: Instant { Instant(offset: .zero) }
    var minimumResolution: Duration { .nanoseconds(1) }
    func fireTimeouts() { lock.withLock { fire = true } }
    func sleep(until deadline: Instant, tolerance: Duration?) async throws {
        if deadline.offset == .seconds(20) {
            while !lock.withLock({ fire }) { try await Task.sleep(for: .milliseconds(5)) }
            return
        }
        lock.withLock { _sleeps.append(deadline.offset) }
        try await Task.sleep(for: .milliseconds(1))
    }
}

/// Never reaches a Mac.
struct DeadTransport: LineTransport {
    struct Dead: Error {}
    let lines = AsyncThrowingStream<Data, Error> { $0.finish() }
    func connect(host: String, port: UInt16) async throws { throw Dead() }
    func send(_ line: Data) async throws { throw Dead() }
    func close() {}
}

/// Refuses chosen hosts, otherwise a real loopback connection; remembers the hosts tried.
final class PickyTransport: LineTransport, @unchecked Sendable {
    static let tried = TriedHosts()
    final class TriedHosts: @unchecked Sendable {
        private let lock = NSLock()
        private var hosts: [String] = []
        var all: [String] { lock.withLock { hosts } }
        func add(_ host: String) { lock.withLock { hosts.append(host) } }
    }
    let real = NWLineTransport()
    let refused: Set<String>
    init(refused: Set<String>) { self.refused = refused }
    var lines: AsyncThrowingStream<Data, Error> { real.lines }
    func connect(host: String, port: UInt16) async throws {
        Self.tried.add(host)
        if refused.contains(host) { throw DeadTransport.Dead() }
        try await real.connect(host: host, port: port)
    }
    func send(_ line: Data) async throws { try await real.send(line) }
    func close() { real.close() }
}

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct MacConnectionTests {
    func invite(_ mac: FakeMac, addresses: [String] = [], host: String = "127.0.0.1") -> PairingInvite {
        PairingInvite(host: host, addresses: addresses, port: mac.port, macName: mac.macName, code: mac.code,
                      minVersion: 2, maxVersion: 2)
    }

    func credentials(_ mac: FakeMac, key: String? = nil, addresses: [String] = []) -> PhoneCredentials {
        PhoneCredentials(deviceID: mac.deviceID, key: key ?? mac.key, macName: mac.macName,
                         invite: invite(mac, addresses: addresses))
    }

    let device = PhoneDeviceInfo(name: "Test iPhone", topic: "dev.bismuth.BismuthMobile")

    func eventually(_ what: String = "condition", _ condition: () -> Bool) async {
        for _ in 0..<500 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(condition(), "timed out waiting for \(what)")
    }

    @Test func pairsAndStoresCredentials() async throws {
        let mac = try await FakeMac.start()
        defer { mac.stop() }
        let store = MemoryCredentialStore()
        let connection = MacConnection(credentials: store)
        try await connection.pair(with: invite(mac), device: device)
        #expect(connection.state == .connected(macName: "Test Mac"))
        let saved = try #require(store.load())
        #expect(saved.key == mac.key)
        #expect(saved.deviceID == mac.deviceID)
        #expect(saved.macName == "Test Mac")
        #expect(saved.invite.port == mac.port)
        connection.disconnect()
    }

    @Test func wrongPairingCodeThrowsRefused() async throws {
        let mac = try await FakeMac.start()
        defer { mac.stop() }
        let store = MemoryCredentialStore()
        let connection = MacConnection(credentials: store)
        var bad = invite(mac)
        bad.code = "000000"
        await #expect(throws: ConnectionError.refused("That code isn't right.")) {
            try await connection.pair(with: bad, device: device)
        }
        #expect(connection.state == .notPaired)
        #expect(store.load() == nil)
    }

    @Test func helloWithStoredKey() async throws {
        let mac = try await FakeMac.start()
        defer { mac.stop() }
        let connection = MacConnection(credentials: MemoryCredentialStore(credentials(mac)))
        await connection.connect()
        #expect(connection.state == .connected(macName: "Test Mac"))
        guard case .helloPhone(let id, let key, let low, let high) = try #require(mac.received.first).request else {
            Issue.record("first line was not helloPhone"); return
        }
        #expect(id == mac.deviceID)
        #expect(key == mac.key)
        #expect(low == RemoteProtocol.phoneVersions.lowerBound)
        #expect(high == RemoteProtocol.phoneVersions.upperBound)
        connection.disconnect()
    }

    @Test func refusedKeyBecomesNotPaired() async throws {
        let mac = try await FakeMac.start()
        defer { mac.stop() }
        let store = MemoryCredentialStore(credentials(mac, key: "stale"))
        let connection = MacConnection(credentials: store)
        await connection.connect()
        #expect(connection.state == .notPaired)
        #expect(store.load() == nil)
    }

    @Test func versionGapBecomesUpdateNeeded() async throws {
        let mac = try await FakeMac.start()
        defer { mac.stop() }
        mac.versionGap = true
        let store = MemoryCredentialStore(credentials(mac))
        let connection = MacConnection(credentials: store)
        await connection.connect()
        #expect(connection.state == .updateNeeded(phone: true))
        #expect(store.load() != nil)
    }

    @Test func repliesMatchByID() async throws {
        let mac = try await FakeMac.start()
        defer { mac.stop() }
        mac.answer = { _ in .hold }
        let connection = MacConnection(credentials: MemoryCredentialStore(credentials(mac)))
        await connection.connect()
        async let chats = connection.request(.chats)
        async let models = connection.request(.models)
        await eventually("both requests to arrive") { mac.received.count == 3 }
        let chatsID = try #require(mac.received.first { $0.request == .chats }?.id)
        let modelsID = try #require(mac.received.first { $0.request == .models }?.id)
        #expect(chatsID != modelsID)
        mac.reply(to: modelsID, .line("models"))
        mac.reply(to: chatsID, .line("chats"))
        #expect(try await chats == .line("chats"))
        #expect(try await models == .line("models"))
        connection.disconnect()
    }

    @Test func refusedReplyIsReturnedNotThrown() async throws {
        let mac = try await FakeMac.start()
        defer { mac.stop() }
        mac.answer = { _ in .reply(.refused("Nope.")) }
        let connection = MacConnection(credentials: MemoryCredentialStore(credentials(mac)))
        await connection.connect()
        #expect(try await connection.request(.stop) == .refused("Nope."))
        connection.disconnect()
    }

    @Test func unknownReplyThrows() async throws {
        let mac = try await FakeMac.start()
        defer { mac.stop() }
        mac.answer = { _ in .reply(.unknown) }
        let connection = MacConnection(credentials: MemoryCredentialStore(credentials(mac)))
        await connection.connect()
        await #expect(throws: ConnectionError.unrecognisedReply) { try await connection.request(.stop) }
        connection.disconnect()
    }

    @Test func requestWithoutConnectionThrows() async {
        let connection = MacConnection(credentials: MemoryCredentialStore())
        await #expect(throws: ConnectionError.notConnected) { try await connection.request(.chats) }
    }

    @Test func eventsStream() async throws {
        let mac = try await FakeMac.start()
        defer { mac.stop() }
        let connection = MacConnection(credentials: MemoryCredentialStore(credentials(mac)))
        await connection.connect()
        var events = connection.events.makeAsyncIterator()
        mac.send(event: .loadChanged("Loading"))
        mac.send(event: .chatListChanged)
        #expect(await events.next() == .loadChanged("Loading"))
        #expect(await events.next() == .chatListChanged)
        connection.disconnect()
    }

    @Test func unknownEventIgnored() async throws {
        let mac = try await FakeMac.start()
        defer { mac.stop() }
        let connection = MacConnection(credentials: MemoryCredentialStore(credentials(mac)))
        await connection.connect()
        var events = connection.events.makeAsyncIterator()
        mac.sendRaw(#"{"event":{"somethingNew":{"a":1}}}"#)
        mac.send(event: .chatListChanged)
        #expect(await events.next() == .chatListChanged)
        connection.disconnect()
    }

    @Test func reconnectBacksOff() async {
        let clock = RecordingClock()
        let mac = MemoryCredentialStore(PhoneCredentials(
            deviceID: UUID(), key: "k", macName: "Mac",
            invite: PairingInvite(host: "h", addresses: [], port: 1, macName: "Mac", code: "c", minVersion: 2, maxVersion: 2)))
        let connection = MacConnection(credentials: mac, transport: { DeadTransport() }, clock: clock)
        let running = Task { await connection.connect() }
        await eventually("seven backoffs") { clock.sleeps.count >= 7 }
        connection.disconnect()
        await running.value
        #expect(Array(clock.sleeps.prefix(7)) == [1, 2, 4, 8, 15, 15, 15].map { Duration.seconds($0) })
        #expect(connection.state == .unreachable(lastSeen: nil))
    }

    @Test func fallsBackToSecondAddress() async throws {
        let mac = try await FakeMac.start()
        defer { mac.stop() }
        let creds = credentials(mac, addresses: ["100.64.0.9", "100.64.0.10"])
        let connection = MacConnection(credentials: MemoryCredentialStore(creds),
                                       transport: { PickyTransport(refused: ["100.64.0.9", "100.64.0.10"]) })
        await connection.connect()
        #expect(connection.state == .connected(macName: "Test Mac"))
        #expect(PickyTransport.tried.all == ["100.64.0.9", "100.64.0.10", "127.0.0.1"])
        connection.disconnect()
    }

    @Test func reconnectAfterDropReplacesBlocksFromSnapshot() async throws {
        let mac = try await FakeMac.start()
        defer { mac.stop() }
        let connection = MacConnection(credentials: MemoryCredentialStore(credentials(mac)))
        await connection.connect()
        var events = connection.events.makeAsyncIterator()
        mac.dropAll()
        // The caller learns it must re-attach: a fresh hello went out and the stream says it fell behind.
        #expect(await events.next() == .fellBehind)
        #expect(mac.helloCount == 2)
        #expect(connection.state == .connected(macName: "Test Mac"))
        connection.disconnect()
    }

    @Test func unpairTellsTheMacThenClearsEverything() async throws {
        let mac = try await FakeMac.start()
        defer { mac.stop() }
        let store = MemoryCredentialStore(credentials(mac))
        let connection = MacConnection(credentials: store)
        await connection.connect()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("unpair-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let cache = OfflineCache(directory: dir)
        cache.save(chats: [])
        try await connection.unpair(clearing: cache)
        #expect(mac.received.contains { $0.request == .forgetThisPhone })
        #expect(store.load() == nil)
        #expect(connection.state == .notPaired)
        #expect(!FileManager.default.fileExists(atPath: dir.path))
    }

    @Test func unpairClearsLocallyWhenTheMacCannotBeReached() async throws {
        let mac = try await FakeMac.start()
        let store = MemoryCredentialStore(credentials(mac))
        mac.stop()
        // Never connected: nothing to tell the Mac.
        let connection = MacConnection(credentials: store)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("unpair-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try await connection.unpair(clearing: OfflineCache(directory: dir))
        #expect(store.load() == nil)
        #expect(connection.state == .notPaired)
    }

    @Test func unpairDoesNotWaitLongForAMacThatStaysSilent() async throws {
        let mac = try await FakeMac.start()
        defer { mac.stop() }
        mac.answer = { _ in .silent }
        let store = MemoryCredentialStore(credentials(mac))
        let connection = MacConnection(credentials: store)
        await connection.connect()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("unpair-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let started = ContinuousClock.now
        try await connection.unpair(clearing: OfflineCache(directory: dir))
        #expect(ContinuousClock.now - started < .seconds(10))
        #expect(store.load() == nil)
    }

    @Test func unansweredRequestTimesOut() async throws {
        let mac = try await FakeMac.start()
        defer { mac.stop() }
        let clock = GatedClock()
        let connection = MacConnection(credentials: MemoryCredentialStore(credentials(mac)), clock: clock)
        await connection.connect()
        mac.answer = { _ in .silent }
        let waiting = Task { try await connection.request(.chats) }
        await eventually("the request to arrive") { mac.received.contains { $0.request == .chats } }
        clock.fireTimeouts()
        await #expect(throws: ConnectionError.timeout) { try await waiting.value }
        connection.disconnect()
    }

    @Test func quickDropsKeepTheBackoff() async throws {
        let mac = try await FakeMac.start()
        defer { mac.stop() }
        let clock = GatedClock()
        let connection = MacConnection(credentials: MemoryCredentialStore(credentials(mac)), clock: clock)
        await connection.connect()
        mac.dropAll()
        await eventually("second hello") { mac.helloCount == 2 }
        await eventually("connected again") { connection.state == .connected(macName: "Test Mac") }
        mac.dropAll()
        await eventually("third hello") { mac.helloCount == 3 }
        #expect(clock.sleeps == [.seconds(1), .seconds(2)])
        connection.disconnect()
    }

    @Test func staleConnectionResetsTheBackoff() async throws {
        let mac = try await FakeMac.start()
        defer { mac.stop() }
        let clock = GatedClock()
        let connection = MacConnection(credentials: MemoryCredentialStore(credentials(mac)), clock: clock,
                                       stableAfter: .milliseconds(100))
        await connection.connect()
        mac.dropAll()  // quick: waits 1 s
        await eventually("second hello") { mac.helloCount == 2 }
        await eventually("connected again") { connection.state == .connected(macName: "Test Mac") }
        try await Task.sleep(for: .milliseconds(200))
        mac.dropAll()  // stayed up: no wait, backoff starts over
        await eventually("third hello") { mac.helloCount == 3 }
        await eventually("connected a third time") { connection.state == .connected(macName: "Test Mac") }
        mac.dropAll()  // quick again: waits 1 s, not 2
        await eventually("fourth hello") { mac.helloCount == 4 }
        #expect(clock.sleeps == [.seconds(1), .seconds(1)])
        connection.disconnect()
    }

    @Test func requestsLeaveInOrder() async throws {
        let mac = try await FakeMac.start()
        defer { mac.stop() }
        let connection = MacConnection(credentials: MemoryCredentialStore(credentials(mac)))
        await connection.connect()
        let tasks = (0..<50).map { n in Task { try await connection.request(.edit(blockID: "\(n)", text: "")) } }
        for task in tasks { _ = try await task.value }
        let order = mac.received.compactMap { message -> Int? in
            if case .edit(let id, _) = message.request { Int(id) } else { nil }
        }
        #expect(order == Array(0..<50))
        connection.disconnect()
    }
}
