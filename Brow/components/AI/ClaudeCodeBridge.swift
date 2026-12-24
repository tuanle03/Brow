import Foundation
import Network
import Combine
import Defaults

/// Listens on localhost for Claude Code hook events (`POST /event`), the limits of
/// its accounts (`POST /limits`) and activities other programs want to show
/// (`POST /activity`).
///
/// Bound to 127.0.0.1, so nothing off this machine reaches it. A web page open in
/// the user's browser could, which is why requests a browser makes are refused.
@MainActor
final class ClaudeCodeBridge: ObservableObject {
    static let shared = ClaudeCodeBridge()

    /// The local port that hook scripts POST events to. Chosen to be different
    /// from Masko's `49152` so both apps can run side by side during testing.
    static let port: UInt16 = 21064

    @Published private(set) var isListening: Bool = false
    @Published private(set) var lastError: String?
    @Published private(set) var lastEvent: ClaudeCodeIncomingEvent?
    @Published private(set) var totalEventsSeen: Int = 0

    private var listener: NWListener?
    private var connections: [NWConnection] = []

    private let port: UInt16
    private let store: ClaudeCodeStore

    /// Tests use a port and a store of their own, next to a running Brow and
    /// without the user's saved rules.
    init(port: UInt16 = ClaudeCodeBridge.port, store: ClaudeCodeStore = .shared) {
        self.port = port
        self.store = store
    }

    func start() {
        guard listener == nil else { return }

        do {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            params.requiredLocalEndpoint = NWEndpoint.hostPort(
                host: .ipv4(.loopback),
                port: NWEndpoint.Port(rawValue: port)!
            )
            let listener = try NWListener(using: params)
            self.listener = listener

            listener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in
                    guard let self else { return }
                    switch state {
                    case .ready:
                        self.isListening = true
                        self.lastError = nil
                    case .failed(let error):
                        self.isListening = false
                        self.lastError = "Listener failed: \(error.localizedDescription)"
                        self.listener = nil
                    case .cancelled:
                        self.isListening = false
                    default:
                        break
                    }
                }
            }

            listener.newConnectionHandler = { [weak self] conn in
                Task { @MainActor in
                    self?.accept(conn)
                }
            }

            listener.start(queue: .global(qos: .userInitiated))
        } catch {
            lastError = "Failed to start listener on :\(Self.port): \(error.localizedDescription)"
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        connections.forEach { $0.cancel() }
        connections.removeAll()
        isListening = false
    }

    private func accept(_ connection: NWConnection) {
        connections.append(connection)
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            Task { @MainActor in
                guard let self, let connection else { return }
                if case .cancelled = state {
                    self.connections.removeAll(where: { $0 === connection })
                }
            }
        }
        receive(on: connection, buffer: Data())
        connection.start(queue: .global(qos: .userInitiated))
    }

    /// Minimal HTTP/1.1 reader: one request with a `Content-Length` body per
    /// connection, no keep-alive, no chunked encoding.
    private nonisolated func receive(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let error {
                NSLog("ClaudeCodeBridge: receive error \(error.localizedDescription)")
                connection.cancel()
                return
            }
            var accumulated = buffer
            if let data { accumulated.append(data) }

            if let request = HTTPRequest.tryParse(accumulated) {
                Task { @MainActor in
                    let response = await self.handle(request: request, on: connection)
                    let bytes = response.serialize()
                    connection.send(content: bytes, completion: .contentProcessed { _ in
                        connection.cancel()
                    })
                }
                return
            }

            if isComplete {
                connection.cancel()
                return
            }
            self.receive(on: connection, buffer: accumulated)
        }
    }

    /// Calls `onClose` if the other side goes away before it got its answer. The
    /// request is complete, so anything that can still arrive is the end.
    private nonisolated func watchForClose(_ connection: NWConnection, onClose: @escaping @MainActor () -> Void) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1) { _, _, isComplete, error in
            if isComplete || error != nil { Task { @MainActor in onClose() } }
        }
    }

    /// Takes the request away once it was answered in the terminal, for the cases in
    /// which no event tells.
    private func watchForStart(of request: PermissionRequestPayload, agent: Int32?, id: UUID) {
        let store = store
        // Hooks from before an update do not report finished tools at all.
        if ClaudeCodeHookInstaller.currentState() == .outdated {
            Task {
                try? await Task.sleep(for: .seconds(55))
                store.withdraw(id)
            }
        }
        guard request.toolName == "Bash", let agent, case let .string(command)? = request.toolInput?["command"] else { return }
        let asked = Date()
        Task {
            repeat {
                try? await Task.sleep(for: .seconds(1), tolerance: .milliseconds(300))
                let hasStarted = await Task.detached(priority: .utility) {
                    CommandProbe.isRunning(command, startedBy: agent, since: asked)
                }.value
                if hasStarted { store.withdraw(id) }
            } while store.pending.contains { $0.id == id }
        }
    }

    /// Reads the file off the main actor. The result comes back after the event
    /// itself was folded in, because every branch of `handle` does that before
    /// it first suspends.
    private func refreshTitle(for event: ClaudeCodeIncomingEvent) {
        Task.detached(priority: .utility) {
            guard let transcript = event.transcript,
                  let title = ClaudeTranscript.generatedTitle(path: transcript.path) else { return }
            await AIAppModel.shared.setGeneratedTitle(title, sessionID: transcript.sessionID)
        }
    }

    private func handle(request: HTTPRequest, on connection: NWConnection) async -> HTTPResponse {
        guard request.isFromLocalProgram else { return .forbidden }
        switch (request.method, request.path) {
        case ("POST", "/event"):
            guard let envelope = try? AgentBridgeEnvelope.decode(request.body) else {
                return .badRequest("Could not parse event JSON")
            }
            guard envelope.source == "claude" else {
                NSLog("ClaudeCodeBridge: unhandled source: \(envelope.source)")
                return .ok(jsonBody: "{}")
            }
            guard let payloadData = try? JSONSerialization.data(withJSONObject: envelope.payloadJSON),
                  let parsed = ClaudeCodeIncomingEvent.decode(from: payloadData) else {
                return .badRequest("Could not parse event JSON")
            }
            lastEvent = parsed
            totalEventsSeen += 1
            return .ok(jsonBody: await handle(event: parsed, context: envelope.context, on: connection))
        case ("POST", "/activity"):
            guard let update = try? JSONDecoder().decode(ActivityUpdate.self, from: request.body) else {
                return .badRequest("Could not parse activity JSON")
            }
            switch AIAppModel.shared.apply(update) {
            case .refused:
                return .badRequest("An activity needs an id and a title")
            case let .finished(activity):
                AttentionCenter.shared.activityFinished(activity)
            case .updated:
                break
            }
            return .ok(jsonBody: "{}")
        case ("POST", "/limits"):
            guard let report = try? JSONDecoder().decode(UsageReport.self, from: request.body) else {
                return .badRequest("Could not parse limits JSON")
            }
            let model = AIAppModel.shared
            let warning = model.usage.apply(report, now: Date())
            if Defaults[.aiUsageLimits] != model.usage.accounts { Defaults[.aiUsageLimits] = model.usage.accounts }
            if let warning, Defaults[.aiLimitWarnings] { AttentionCenter.shared.limitReached(warning) }
            return .ok(jsonBody: "{}")
        case ("GET", "/healthz"):
            return .ok(jsonBody: #"{"ok":true}"#)
        default:
            return .notFound
        }
    }

    /// Folds the event into the session list and returns the hook's output. For a
    /// permission request that takes until the request is settled.
    private func handle(
        event: ClaudeCodeIncomingEvent,
        context: AgentBridgeEnvelope.HookRuntimeContextDTO?,
        on connection: NWConnection
    ) async -> String {
        let model = AIAppModel.shared

        if case let .permissionRequest(payload) = event.event {
            // A saved rule answers without the request ever showing up.
            guard store.savedDecision(for: payload) == nil else {
                return await store.handlePermissionRequest(payload, rawJSON: event.rawJSON)
            }
            let id = UUID()
            model.ingest(ClaudeEventMapping.mapClaudeEvent(event, context: context, askID: id.uuidString))
            refreshTitle(for: event)
            watchForClose(connection) { [store] in store.withdraw(id) }
            watchForStart(of: payload, agent: context?.agentPID, id: id)
            let output = await store.handlePermissionRequest(payload, rawJSON: event.rawJSON, id: id)
            if let sessionID = payload.sessionID {
                model.ingest([.actionableStateResolved(ActionableStateResolved(
                    sessionID: sessionID, summary: "Working", timestamp: Date(), askID: id.uuidString
                ))])
            }
            return output
        }

        model.ingest(ClaudeEventMapping.mapClaudeEvent(event, context: context))
        switch event.event {
        case .sessionStart:
            refreshTitle(for: event)
        case let .userPromptSubmit(payload):
            refreshTitle(for: event)
            store.withdrawAll(sessionID: payload.sessionID, agentID: nil)
        case let .toolStarted(call):
            store.withdraw(overtakenBy: call)
        case let .toolFinished(call):
            store.withdraw(finished: call)
        case let .subagentStopped(payload):
            if let agentID = payload.agentID { store.withdrawAll(sessionID: payload.sessionID, agentID: agentID) }
        case let .stop(payload):
            refreshTitle(for: event)
            turnEnded(payload.sessionID)
        case let .stopFailed(payload):
            turnEnded(payload.sessionID)
        case let .interrupted(payload) where payload.agentID == nil:
            store.withdrawAll(sessionID: payload.sessionID, agentID: nil)
        case let .sessionEnd(payload):
            store.withdrawAll(sessionID: payload.sessionID)
        case .notification, .subagentStarted, .interrupted, .permissionRequest, .unknown:
            break
        }
        return "{}"
    }

    private func turnEnded(_ sessionID: String?) {
        guard let sessionID else { return }
        store.withdrawAll(sessionID: sessionID, agentID: nil)
        AttentionCenter.shared.turnFinished(sessionID)
    }
}

// MARK: - Agent bridge envelope

/// The enriched envelope `BrowAgentHook` POSTs: `{"source","payload","context"}`.
/// Back-compat: a raw Claude hook payload with no top-level `"source"` key
/// (the shape the legacy inline-curl hook still sends) is treated as
/// `source == "claude"` with the whole object as the payload.
struct AgentBridgeEnvelope {
    let source: String
    let payloadJSON: [String: Any]
    let context: HookRuntimeContextDTO?

    struct HookRuntimeContextDTO: Decodable {
        var terminalApp: String?
        var bundleID: String?
        var tty: String?
        /// The Claude Code process.
        var agentPID: Int32?
        var terminalSessionID: String?
        var tmuxSocket: String?
        var tmuxPane: String?
        var cwd: String?
    }

    static func decode(_ data: Data) throws -> AgentBridgeEnvelope {
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "AgentBridge", code: 1)
        }
        if let source = obj["source"] as? String, let payload = obj["payload"] as? [String: Any] {
            let ctx = (obj["context"] as? [String: Any]).flatMap {
                try? JSONDecoder().decode(HookRuntimeContextDTO.self, from: JSONSerialization.data(withJSONObject: $0))
            }
            return AgentBridgeEnvelope(source: source, payloadJSON: payload, context: ctx)
        }
        return AgentBridgeEnvelope(source: "claude", payloadJSON: obj, context: nil)
    }
}

// MARK: - HTTP support (minimal, internal)

struct HTTPRequest {
    let method: String
    let path: String
    /// Names in lower case.
    let headers: [String: String]
    let body: Data

    /// False for anything a browser sends on behalf of a page. Every browser adds
    /// `Sec-Fetch-*` or `Origin` to such a request, and a page that points its own
    /// domain at 127.0.0.1 is given away by the `Host`.
    var isFromLocalProgram: Bool {
        guard !headers.keys.contains(where: { $0 == "origin" || $0.hasPrefix("sec-fetch-") }) else { return false }
        guard let host = headers["host"] else { return true }
        return ["127.0.0.1", "localhost"].contains(host.split(separator: ":").first.map(String.init) ?? "")
    }

    static func tryParse(_ data: Data) -> HTTPRequest? {
        // Locate end of headers (CRLF CRLF)
        let separator = Data([0x0D, 0x0A, 0x0D, 0x0A])
        guard let headerEndRange = data.range(of: separator) else { return nil }

        let headerData = data.subdata(in: 0..<headerEndRange.lowerBound)
        guard let headerString = String(data: headerData, encoding: .utf8) else { return nil }
        let lines = headerString.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return nil }
        let parts = requestLine.split(separator: " ", maxSplits: 2).map(String.init)
        guard parts.count >= 2 else { return nil }
        let method = parts[0]
        let path = parts[1]

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = String(line[..<colon]).trimmingCharacters(in: .whitespaces).lowercased()
            let value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            headers[key] = value
        }

        let bodyStart = headerEndRange.upperBound
        let body: Data
        if let contentLength = headers["content-length"].flatMap(Int.init), contentLength > 0 {
            guard data.count >= bodyStart + contentLength else { return nil }
            body = data.subdata(in: bodyStart..<(bodyStart + contentLength))
        } else {
            body = Data()
        }

        return HTTPRequest(method: method, path: path, headers: headers, body: body)
    }
}

private struct HTTPResponse {
    let status: Int
    let reason: String
    let bodyData: Data
    let contentType: String

    static func ok(jsonBody: String) -> HTTPResponse {
        HTTPResponse(status: 200, reason: "OK",
                     bodyData: Data(jsonBody.utf8),
                     contentType: "application/json")
    }
    static func badRequest(_ message: String) -> HTTPResponse {
        HTTPResponse(status: 400, reason: "Bad Request",
                     bodyData: Data(message.utf8),
                     contentType: "text/plain")
    }
    static var forbidden: HTTPResponse {
        HTTPResponse(status: 403, reason: "Forbidden", bodyData: Data("forbidden".utf8), contentType: "text/plain")
    }
    static var notFound: HTTPResponse {
        HTTPResponse(status: 404, reason: "Not Found",
                     bodyData: Data("not found".utf8),
                     contentType: "text/plain")
    }

    func serialize() -> Data {
        var output = "HTTP/1.1 \(status) \(reason)\r\n"
        output += "Content-Type: \(contentType)\r\n"
        output += "Content-Length: \(bodyData.count)\r\n"
        output += "Connection: close\r\n"
        output += "\r\n"
        var bytes = Data(output.utf8)
        bytes.append(bodyData)
        return bytes
    }
}
