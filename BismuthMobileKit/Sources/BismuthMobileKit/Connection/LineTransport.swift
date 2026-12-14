import Foundation

/// A byte pipe to the Mac that delivers one JSON message per line.
public protocol LineTransport: Sendable {
    func connect(host: String, port: UInt16) async throws
    /// Sends `line` as given; the caller includes the trailing newline.
    func send(_ line: Data) async throws
    /// Incoming lines without their newline. Finishes when the connection ends; throws if it failed.
    var lines: AsyncThrowingStream<Data, Error> { get }
    /// Ends the connection and finishes `lines`.
    func close()
}
