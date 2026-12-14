import BismuthWire
import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import BismuthMobileKit

/// The phone half of the end-to-end run against a real Bismuth on this Mac (`LivePhoneEndToEndTests` in the Bismuth repo),
/// over the Mac's real Tailscale address. Skipped unless `BISMUTH_E2E_DIR` is set. The Mac test writes `link.txt` there and
/// waits for `attached.txt`, `measured.txt` and `done.txt` from this one; this one writes `phone.json` for the Mac to check.
@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["BISMUTH_E2E_DIR"] != nil))
struct LiveMacTests {
    private static func textLength(_ chat: ChatModel) -> Int {
        var total = 0
        for item in chat.blocks {
            switch item.block {
            case .assistant(_, let text, _), .thinking(_, let text): total += text.count
            default: break
            }
        }
        return total
    }

    private static func png() throws -> Data {
        let context = try #require(CGContext(data: nil, width: 640, height: 480, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(red: 0.1, green: 0.1, blue: 0.3, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 640, height: 480))
        context.setFillColor(CGColor(red: 0.9, green: 0.1, blue: 0.1, alpha: 1))
        context.fillEllipse(in: CGRect(x: 170, y: 90, width: 300, height: 300))
        let image = try #require(context.makeImage())
        let out = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        return out as Data
    }

    private func waitFor(_ timeout: Double, _ condition: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(timeout)
        while ContinuousClock.now < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(2))
        }
        return condition()
    }

    /// The reply has ended: nothing generating and the newest block is the model's text.
    private func settled(_ chat: ChatModel) -> Bool {
        guard !chat.flags.generating, let last = chat.blocks.last?.block else { return false }
        if case .assistant(_, let text, _) = last { return !text.isEmpty }
        return false
    }

    private func toolBlock(_ chat: ChatModel, status: ToolStatus) -> (id: String, record: ToolBlockRecord)? {
        for item in chat.blocks {
            if case .tool(let id, let record) = item.block, record.status == status { return (id, record) }
        }
        return nil
    }

    @Test func phoneEndToEnd() async throws {
        let dir = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["BISMUTH_E2E_DIR"]), isDirectory: true)
        let fm = FileManager.default
        func exists(_ name: String) -> Bool { fm.fileExists(atPath: dir.appendingPathComponent(name).path) }
        var steps: [String: String] = [:]
        var out: [String: Any] = [:]
        var sentTexts: [String] = []
        func step(_ name: String, _ ok: Bool, _ detail: String = "") {
            steps[name] = (ok ? "pass" : "FAIL") + (detail.isEmpty ? "" : " - " + detail)
            print("LIVE_E2E_PHONE \(name): \(steps[name]!)")
            if !ok { Issue.record("\(name) \(detail)") }
        }
        func finish() {
            out["steps"] = steps
            out["sentTexts"] = sentTexts
            if let data = try? JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: dir.appendingPathComponent("phone.json"))
            }
            fm.createFile(atPath: dir.appendingPathComponent("done.txt").path, contents: Data("1".utf8))
        }
        defer { finish() }

        // Pair from the link the Mac wrote.
        let linkAppeared = await waitFor(600) { exists("link.txt") }
        step("linkFromMac", linkAppeared, "link.txt did not appear within 600 s: is the Mac half running?")
        guard linkAppeared else { return }
        let link = try String(contentsOf: dir.appendingPathComponent("link.txt"), encoding: .utf8)
        let credentials = MemoryCredentialStore()
        let connection = MacConnection(credentials: credentials)
        defer { connection.disconnect() }
        let pairing = PairingModel(connection: connection, deviceName: "E2E phone", topic: "app.bismuth.phone")
        let pairStart = ContinuousClock.now
        let paired = await pairing.pair(link: link)
        step("pair", paired, pairing.error ?? "")
        guard paired else { return }
        out["pairMs"] = Double((ContinuousClock.now - pairStart).components.attoseconds / 1_000_000_000_000_000)
        guard case .connected = connection.state else { step("connected", false, "\(connection.state)"); return }
        let registered = try? await connection.request(.registerPush(token: "e2e0123456789abcdef", environment: .development,
                                                                     topic: "app.bismuth.phone"))
        step("registerPush", registered != nil, "\(String(describing: registered))")

        let list = ChatListModel(connection: connection)
        let chat = ChatModel(connection: connection)
        await list.refresh()
        step("chatList", !list.chats.isEmpty && !list.isOffline, "\(list.chats.count) chats")

        // Attach to the window's chat (the Mac's current one) so the Mac measures with a phone attached.
        // A phone's list marks only its own chat as current, so the window's chat is the one chat the list holds.
        guard list.chats.count == 1, let windowChat = list.chats.first else { step("windowChat", false, "\(list.chats.count) chats"); return }
        await chat.open(windowChat.id)
        step("openWindowChat", !chat.isReadOnly && chat.chatID == windowChat.id, chat.lastError ?? "")
        let windowTimeline = TimelineBox()
        fm.createFile(atPath: dir.appendingPathComponent("attached.txt").path, contents: Data("1".utf8))
        let windowBaseline = chat.blocks.count
        var lastLength = -1
        let measuredBy = ContinuousClock.now + .seconds(600)
        while !exists("measured.txt"), ContinuousClock.now < measuredBy {
            let length = Self.textLength(chat)
            if length != lastLength { windowTimeline.note(length); lastLength = length }
            try? await Task.sleep(for: .milliseconds(2))
        }
        out["windowTimeline"] = windowTimeline.samples
        step("windowRunsSeen", chat.blocks.count > windowBaseline, "\(chat.blocks.count - windowBaseline) new blocks")

        // A new chat, and a message that streams.
        await chat.open(nil)
        let phoneChatID = chat.chatID
        out["chatID"] = phoneChatID?.uuidString ?? ""
        step("newChat", !chat.isReadOnly && phoneChatID != nil && phoneChatID != windowChat.id, chat.lastError ?? "")
        step("permissionLevel", chat.permissionLevel == .askFirst, "\(String(describing: chat.permissionLevel))")

        let streamTimeline = TimelineBox()
        func send(_ text: String, photos: [Data] = []) async -> String? {
            sentTexts.append(text)
            return await chat.send(text, photos: photos)
        }
        func waitIdle(_ seconds: Double) async -> Bool {
            // Idle after the reply began: generating went true at some point, or text arrived, and is now false.
            await waitFor(seconds) {
                let length = Self.textLength(chat)
                if length != lastLength { streamTimeline.note(length); lastLength = length }
                return !chat.flags.generating && length > 0
            }
        }

        let streamPrompt = "Explain in about 120 words why bismuth crystals grow as stair-stepped hoppers."
        lastLength = 0
        let sentAt = Date().timeIntervalSince1970
        let refusal = await send(streamPrompt)
        step("sendText", refusal == nil, refusal ?? "")
        var firstEventMs: Double?
        _ = await waitFor(120) {
            let length = Self.textLength(chat)
            if length != lastLength { streamTimeline.note(length); lastLength = length }
            if firstEventMs == nil, length > 0 { firstEventMs = (Date().timeIntervalSince1970 - sentAt) * 1000 }
            return firstEventMs != nil
        }
        _ = await waitIdle(300)
        out["streamTimeline"] = streamTimeline.samples
        out["sendToFirstTextOnPhoneMs"] = firstEventMs ?? -1
        step("streamed", Self.textLength(chat) > 40 && !streamTimeline.samples.isEmpty,
             "\(streamTimeline.samples.count) updates, first text \(Int(firstEventMs ?? -1)) ms after send")

        // A photo.
        let photoRefusal = await send("What colour is the big circle in the picture?", photos: [try Self.png()])
        step("sendPhoto", photoRefusal == nil, photoRefusal ?? "")
        let sawImage = await waitFor(60) {
            chat.blocks.contains { if case .user(_, _, let images) = $0.block { return images.count == 1 } else { return false } }
        }
        step("photoBlock", sawImage)
        _ = await waitFor(300) { settled(chat) }

        // A tool that needs approval, approved from the phone.
        var approved = false
        for (attempt, prompt) in ["Run the shell command ls in your current folder and tell me the file names it prints.",
                                  "Use the run_shell tool now with the command `ls`. Do not answer before the tool has run."].enumerated() {
            let r = await send(prompt)
            if r != nil { step("sendToolPrompt\(attempt)", false, r ?? ""); break }
            let asked = await waitFor(90) { toolBlock(chat, status: .awaitingApproval) != nil }
            if let pending = toolBlock(chat, status: .awaitingApproval), asked {
                out["approvalTool"] = pending.record.call.name
                await chat.approve(pending.id, always: false)
                approved = await waitFor(180) {
                    chat.blocks.contains { if case .tool(_, let r) = $0.block { return r.status == .done || r.status == .failed } else { return false } }
                }
                break
            }
            // No approval asked within 3 minutes: the model did not call the tool; stop and retry once, more explicitly.
            await chat.stop()
            _ = await waitFor(60) { !chat.flags.generating }
            if attempt == 0 { try? await Task.sleep(for: .seconds(1)) }
        }
        step("toolApproval", approved, approved ? "approved from the phone, tool ran" : "no approval asked")
        _ = await waitFor(300) { settled(chat) }

        // Disconnect in the middle of a reply, reconnect, and the transcript is complete.
        _ = await send("Write a detailed 300 word story about someone growing bismuth crystals at home.")
        let midReply = await waitFor(120) { Self.textLength(chat) > 0 && chat.flags.generating
            && chat.blocks.contains { if case .assistant(_, let t, _) = $0.block { return t.count > 60 } else { return false } } }
        step("midReply", midReply)
        connection.disconnect()
        try? await Task.sleep(for: .seconds(2))
        let reconnectStart = ContinuousClock.now
        await connection.connect()
        out["reconnectMs"] = Double((ContinuousClock.now - reconnectStart).components.seconds * 1000
                                    + (ContinuousClock.now - reconnectStart).components.attoseconds / 1_000_000_000_000_000)
        step("reconnect", { if case .connected = connection.state { return true } else { return false } }(), "\(connection.state)")
        let recovered = await waitFor(300) { !chat.isReadOnly && settled(chat) }
        step("transcriptAfterReconnect", recovered, "\(chat.blocks.count) blocks")
        // The Mac may still be finishing the reply when the snapshot came; wait for the end and a final refresh.
        await chat.open(chat.chatID)
        _ = await waitFor(120) { settled(chat) }
        var assistantTexts: [String: String] = [:]
        for item in chat.blocks { if case .assistant(let id, let text, _) = item.block { assistantTexts[id] = text } }
        out["assistantTexts"] = assistantTexts

        // A model switch that would stop a running reply is refused with a count, and nothing is switched.
        _ = await send("Write a 400 word essay about the history of glass making.")
        _ = await waitFor(120) { chat.flags.generating && Self.textLength(chat) > 0 }
        let picker = ModelPickerModel(connection: connection)
        await picker.load()
        let target = picker.models.rows.first { !$0.isLoaded && $0.disabledReason == nil }
        if let target {
            await picker.select(target)
            step("wouldStop", picker.pendingStop != nil && !picker.didSwitch,
                 "pending=\(String(describing: picker.pendingStop?.count)) error=\(picker.lastError ?? "")")
            picker.cancel()
        } else {
            step("wouldStop", false, "no other model to pick (\(picker.models.rows.count) rows)")
        }
        await chat.stop()
        _ = await waitFor(120) { !chat.flags.generating }
    }
}

@MainActor
private final class TimelineBox {
    var samples: [[Double]] = []
    func note(_ length: Int) { samples.append([Date().timeIntervalSince1970, Double(length)]) }
}
