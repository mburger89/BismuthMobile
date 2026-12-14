import BismuthWire
import Foundation
import Observation

/// The model picker: the Mac's models, and switching to one. A switch that would stop running replies asks first.
@MainActor @Observable
public final class ModelPickerModel {
    public private(set) var models = RemoteModels(rows: [])
    public private(set) var lastError: String?
    /// Set when the Mac said picking this model would stop `count` running replies; cleared by `confirm()` or `cancel()`.
    public private(set) var pendingStop: (row: RemoteModelRow, count: Int)?
    /// True after a switch the Mac accepted, so the screen can close.
    public private(set) var didSwitch = false

    @ObservationIgnored private let connection: MacConnection

    public init(connection: MacConnection) { self.connection = connection }

    /// The confirmation question for `count` running replies.
    public static func stopQuestion(count: Int) -> String {
        "This stops \(count) running \(count == 1 ? "reply" : "replies"). Switch anyway?"
    }

    public func load() async {
        do {
            switch try await connection.request(.models) {
            case .models(let list): models = list; lastError = nil
            case .refused(let text): lastError = text
            default: break
            }
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func select(_ row: RemoteModelRow) async { await switchTo(row, stopRunning: false) }

    public func confirm() async {
        guard let pending = pendingStop else { return }
        pendingStop = nil
        await switchTo(pending.row, stopRunning: true)
    }

    public func cancel() { pendingStop = nil }

    private func switchTo(_ row: RemoteModelRow, stopRunning: Bool) async {
        lastError = nil
        do {
            switch try await connection.request(.switchModel(name: row.name, stopRunning: stopRunning)) {
            case .wouldStop(let count): pendingStop = (row, count)
            case .refused(let text): lastError = text
            default: didSwitch = true
            }
        } catch {
            lastError = error.localizedDescription
        }
    }
}
