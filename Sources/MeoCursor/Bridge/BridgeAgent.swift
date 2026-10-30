import Foundation

/// Outbound WebSocket agent: pushes Portal snapshots and executes remote commands.
final class BridgeAgent: NSObject, URLSessionWebSocketDelegate {
    enum Status: Equatable {
        case disabled
        case registering
        case connecting
        case online
        case offline(String?)
    }

    private let viewModel: PortalViewModel
    private let sleepAssertion = SleepAssertion()
    private let ioQueue = DispatchQueue(label: "com.meetrice.meocursor.bridge", qos: .utility)

    private var session: URLSession!
    private var task: URLSessionWebSocketTask?
    private var status: Status = .disabled
    private var wantsRunning = false
    /// Bumped on every intentional connect/stop so stale cancel/close callbacks are ignored.
    private var connectionGeneration = 0
    private var reconnectAttempt = 0
    private var lastSnapshotJSON: Data?
    private var pingTimer: DispatchSourceTimer?
    private var reconnectWorkItem: DispatchWorkItem?
    private var commandSerial = DispatchQueue(label: "com.meetrice.meocursor.bridge.cmd")
    private var authSentForGeneration = 0

    var onStatusChange: ((Status) -> Void)?
    var onPairCode: ((String, Int) -> Void)?
    var lastPairCode: String?
    var lastError: String?

    var currentStatus: Status { status }

    private(set) var agentId: String? {
        get { UserDefaults.standard.string(forKey: "meocursor.bridge.agentId") }
        set { UserDefaults.standard.set(newValue, forKey: "meocursor.bridge.agentId") }
    }

    init(viewModel: PortalViewModel) {
        self.viewModel = viewModel
        super.init()
        let config = URLSessionConfiguration.default
        config.waitsForConnectivity = true
        session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }

    /// Start if not already wanting a connection. Safe to call repeatedly.
    func start() {
        ioQueue.async { [weak self] in
            guard let self else { return }
            if self.wantsRunning {
                if case .online = self.status { return }
                if case .connecting = self.status { return }
                if case .registering = self.status { return }
                // Was wanting but offline — kick reconnect once.
                self.connectWS()
                return
            }
            self.wantsRunning = true
            self.publishStatus(.connecting)
            self.ensureCredentialsAndConnect()
        }
    }

    /// Force a single clean reconnect (e.g. Relay URL changed).
    func restart() {
        ioQueue.async { [weak self] in
            guard let self else { return }
            self.wantsRunning = true
            self.reconnectAttempt = 0
            self.cancelReconnect()
            self.publishStatus(.connecting)
            self.ensureCredentialsAndConnect()
        }
    }

    func stop() {
        ioQueue.async { [weak self] in
            guard let self else { return }
            self.wantsRunning = false
            self.cancelReconnect()
            self.connectionGeneration += 1
            self.sleepAssertion.stop()
            self.stopPing()
            let old = self.task
            self.task = nil
            old?.cancel(with: .goingAway, reason: nil)
            self.publishStatus(.disabled)
        }
    }

    func refreshPairCode(completion: ((Result<(String, Int), Error>) -> Void)? = nil) {
        ioQueue.async { [weak self] in
            guard let self else { return }
            do {
                if BridgeKeychain.load(account: "agentToken") == nil || self.agentId == nil {
                    try self.registerAgent()
                }
                let token = try self.requireAgentToken()
                let base = Preferences.relayBaseURL
                guard let url = URL(string: base + "/v1/pair/start") else {
                    throw BridgeError.http("bad relay URL")
                }
                var req = URLRequest(url: url)
                req.httpMethod = "POST"
                req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                let (data, resp) = try self.syncRequest(req)
                guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                    let body = String(data: data, encoding: .utf8) ?? ""
                    throw BridgeError.http("pair/start failed (\( (resp as? HTTPURLResponse)?.statusCode ?? -1 )) \(body)")
                }
                let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any]
                guard let code = obj?["code"] as? String else { throw BridgeError.http("no code") }
                let ttl = obj?["expiresInSec"] as? Int ?? 300
                self.lastPairCode = code
                DispatchQueue.main.async {
                    self.onPairCode?(code, ttl)
                    completion?(.success((code, ttl)))
                }
            } catch {
                DispatchQueue.main.async { completion?(.failure(error)) }
            }
        }
    }

    func publishSnapshot(_ snap: PortalSnapshot) {
        guard case .online = status else { return }
        ioQueue.async { [weak self] in
            self?.sendSnapshot(snap)
        }
    }

    func applySleepPreferenceChanged() {
        ioQueue.async { [weak self] in
            self?.updateSleepAssertion()
        }
    }

    // MARK: - Connect

    private func ensureCredentialsAndConnect() {
        do {
            if BridgeKeychain.load(account: "agentToken") == nil || agentId == nil {
                publishStatus(.registering)
                try registerAgent()
            }
            connectWS()
        } catch {
            lastError = error.localizedDescription
            publishStatus(.offline(error.localizedDescription))
            scheduleReconnect()
        }
    }

    private func registerAgent() throws {
        let base = Preferences.relayBaseURL
        guard let url = URL(string: base + "/v1/agents/register") else {
            throw BridgeError.http("bad relay URL")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let name = Host.current().localizedName ?? "MeoCursor Mac"
        req.httpBody = try JSONSerialization.data(withJSONObject: ["name": name])
        let (data, resp) = try syncRequest(req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw BridgeError.http("register failed")
        }
        let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard let id = obj?["agentId"] as? String, let token = obj?["agentToken"] as? String else {
            throw BridgeError.http("bad register payload")
        }
        agentId = id
        BridgeKeychain.save(account: "agentToken", secret: token)
        NSLog("[MeoCursor] bridge registered agent %@", id)
    }

    private func connectWS() {
        guard wantsRunning else { return }
        cancelReconnect()
        stopPing()

        connectionGeneration += 1
        let gen = connectionGeneration
        let old = task
        task = nil
        // Cancel previous socket; its callbacks must not clear the new task.
        old?.cancel(with: .goingAway, reason: nil)

        let base = Preferences.relayBaseURL
        let wsBase = base
            .replacingOccurrences(of: "https://", with: "wss://")
            .replacingOccurrences(of: "http://", with: "ws://")
        guard let url = URL(string: wsBase + "/v1/ws") else {
            publishStatus(.offline("bad relay URL"))
            return
        }
        publishStatus(.connecting)
        let t = session.webSocketTask(with: url)
        task = t
        t.resume()
        receiveLoop(generation: gen, webSocketTask: t)
    }

    private func sendAuth(generation: Int) {
        guard generation == connectionGeneration, task != nil else { return }
        guard authSentForGeneration != generation else { return }
        guard let token = try? requireAgentToken() else { return }
        authSentForGeneration = generation
        sendEnvelope(BridgeEnvelope(type: BridgeMessageType.auth, payload: [
            "role": "agent",
            "token": token,
        ]))
    }

    private func requireAgentToken() throws -> String {
        guard let t = BridgeKeychain.load(account: "agentToken"), !t.isEmpty else {
            throw BridgeError.http("missing agent token")
        }
        return t
    }

    private func receiveLoop(generation: Int, webSocketTask: URLSessionWebSocketTask) {
        webSocketTask.receive { [weak self] result in
            guard let self else { return }
            self.ioQueue.async {
                guard self.connectionGeneration == generation, self.task === webSocketTask else { return }
                switch result {
                case .failure(let err):
                    NSLog("[MeoCursor] bridge ws receive error: %@", err.localizedDescription)
                    self.handleDisconnect(reason: err.localizedDescription, generation: generation, webSocketTask: webSocketTask)
                case .success(let message):
                    self.handleMessage(message, generation: generation)
                    self.receiveLoop(generation: generation, webSocketTask: webSocketTask)
                }
            }
        }
    }

    private func handleMessage(_ message: URLSessionWebSocketTask.Message, generation: Int) {
        let data: Data
        switch message {
        case .data(let d): data = d
        case .string(let s): data = Data(s.utf8)
        @unknown default: return
        }
        guard let env = try? BridgeEnvelope.decode(data) else { return }

        switch env.type {
        case BridgeMessageType.authOk:
            guard generation == connectionGeneration else { return }
            reconnectAttempt = 0
            publishStatus(.online)
            startPing()
            updateSleepAssertion()
            let snap = viewModel.snapshot
            sendSnapshot(snap)
        case BridgeMessageType.commandPromptSend:
            handlePromptCommand(env)
        case BridgeMessageType.commandProjectOpen:
            handleOpenCommand(env)
        case BridgeMessageType.pong, BridgeMessageType.deviceJoined:
            break
        case BridgeMessageType.error:
            let msg = env.payloadString("message") ?? "error"
            NSLog("[MeoCursor] bridge error: %@", msg)
        default:
            break
        }
    }

    private func handlePromptCommand(_ env: BridgeEnvelope) {
        let commandId = env.id ?? env.payloadString("commandId") ?? UUID().uuidString
        let projectId = env.payloadString("projectId") ?? ""
        let text = env.payloadString("text") ?? ""
        commandSerial.async {
            let outcome = DispatchQueue.main.sync {
                BridgeCommandHandler.handlePromptSend(projectId: projectId, text: text, viewModel: self.viewModel)
            }
            self.ioQueue.async {
                self.sendCommandResult(commandId: commandId, outcome: outcome)
            }
        }
    }

    private func handleOpenCommand(_ env: BridgeEnvelope) {
        let commandId = env.id ?? env.payloadString("commandId") ?? UUID().uuidString
        let projectId = env.payloadString("projectId") ?? ""
        commandSerial.async {
            let outcome = DispatchQueue.main.sync {
                BridgeCommandHandler.handleProjectOpen(projectId: projectId, viewModel: self.viewModel)
            }
            self.ioQueue.async {
                self.sendCommandResult(commandId: commandId, outcome: outcome)
            }
        }
    }

    private func sendCommandResult(commandId: String, outcome: BridgeCommandOutcome) {
        var payload: [String: Any] = [
            "commandId": commandId,
            "status": outcome.status,
        ]
        if let c = outcome.code { payload["code"] = c }
        if let m = outcome.message { payload["message"] = m }
        sendEnvelope(BridgeEnvelope(type: BridgeMessageType.commandResult, payload: payload, id: commandId))
    }

    private func sendSnapshot(_ snap: PortalSnapshot) {
        let payload = BridgeSnapshotEncoder.encode(
            snap,
            includeBody: Preferences.remoteSyncTranscriptBody,
            maxPreviewChars: Preferences.remoteMaxPreviewChars
        )
        guard let data = try? JSONSerialization.data(withJSONObject: payload) else { return }
        if data == lastSnapshotJSON { return }
        lastSnapshotJSON = data
        let root: [String: Any] = [
            "v": 1,
            "type": BridgeMessageType.snapshotFull,
            "ts": Int(Date().timeIntervalSince1970),
            "payload": payload,
        ]
        guard let raw = try? JSONSerialization.data(withJSONObject: root),
              let str = String(data: raw, encoding: .utf8) else { return }
        task?.send(.string(str)) { _ in }
    }

    private func sendEnvelope(_ env: BridgeEnvelope) {
        guard let data = try? env.jsonData(), let str = String(data: data, encoding: .utf8) else { return }
        task?.send(.string(str)) { _ in }
    }

    private func handleDisconnect(reason: String?, generation: Int, webSocketTask: URLSessionWebSocketTask) {
        guard connectionGeneration == generation, task === webSocketTask || task == nil else { return }
        stopPing()
        sleepAssertion.stop()
        if task === webSocketTask {
            task = nil
        }
        lastSnapshotJSON = nil
        guard wantsRunning else {
            publishStatus(.disabled)
            return
        }
        publishStatus(.offline(reason))
        scheduleReconnect()
    }

    private func scheduleReconnect() {
        guard wantsRunning else { return }
        cancelReconnect()
        reconnectAttempt += 1
        let delay = min(30.0, pow(2.0, Double(min(reconnectAttempt, 4))))
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.wantsRunning else { return }
            self.connectWS()
        }
        reconnectWorkItem = work
        ioQueue.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func cancelReconnect() {
        reconnectWorkItem?.cancel()
        reconnectWorkItem = nil
    }

    private func startPing() {
        stopPing()
        let gen = connectionGeneration
        let t = DispatchSource.makeTimerSource(queue: ioQueue)
        t.schedule(deadline: .now() + 20, repeating: 20)
        t.setEventHandler { [weak self] in
            guard let self, self.connectionGeneration == gen else { return }
            self.sendEnvelope(BridgeEnvelope(type: BridgeMessageType.ping))
        }
        t.resume()
        pingTimer = t
    }

    private func stopPing() {
        pingTimer?.cancel()
        pingTimer = nil
    }

    private func updateSleepAssertion() {
        if Preferences.remotePreventSleep, case .online = status {
            sleepAssertion.start()
        } else {
            sleepAssertion.stop()
        }
    }

    private func publishStatus(_ s: Status) {
        status = s
        DispatchQueue.main.async { self.onStatusChange?(s) }
    }

    private func syncRequest(_ req: URLRequest) throws -> (Data, URLResponse) {
        let box = DispatchSemaphore(value: 0)
        var result: Result<(Data, URLResponse), Error>!
        session.dataTask(with: req) { data, resp, err in
            if let err { result = .failure(err) }
            else if let data, let resp { result = .success((data, resp)) }
            else { result = .failure(BridgeError.http("empty response")) }
            box.signal()
        }.resume()
        box.wait()
        return try result.get()
    }

    // MARK: URLSessionWebSocketDelegate

    func urlSession(
        _ session: URLSession,
        webSocketTask: URLSessionWebSocketTask,
        didOpenWithProtocol protocol: String?
    ) {
        ioQueue.async { [weak self] in
            guard let self, self.task === webSocketTask else { return }
            self.sendAuth(generation: self.connectionGeneration)
        }
    }

    func urlSession(
        _ session: URLSession,
        webSocketTask: URLSessionWebSocketTask,
        didCloseWith closeCode: URLSessionWebSocketTask.CloseCode,
        reason: Data?
    ) {
        ioQueue.async { [weak self] in
            guard let self else { return }
            self.handleDisconnect(
                reason: "closed \(closeCode.rawValue)",
                generation: self.connectionGeneration,
                webSocketTask: webSocketTask
            )
        }
    }
}

enum BridgeError: LocalizedError {
    case http(String)
    var errorDescription: String? {
        switch self {
        case .http(let s): return s
        }
    }
}
