import Foundation
import CryptoKit
import AppKit
import ImageIO
import UniformTypeIdentifiers
import Darwin
import AnalogCore

/// Finds non-loopback IPv4 addresses on the local Mac so the host can share `ip:port` with Windows peers.
func radioMultiplayerLocalIPv4Addresses() -> [String] {
    var result: [String] = []
    var ifaddr: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return result }
    defer { freeifaddrs(ifaddr) }

    var ptr: UnsafeMutablePointer<ifaddrs>? = first
    while let current = ptr {
        let flags = Int32(current.pointee.ifa_flags)
        let isUp = (flags & IFF_UP) != 0
        let isLoopback = (flags & IFF_LOOPBACK) != 0
        if isUp, !isLoopback, let addr = current.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) {
            var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &hostname, socklen_t(hostname.count),
                           nil, 0, NI_NUMERICHOST) == 0 {
                let ip = String(decoding: hostname.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
                if !ip.hasPrefix("169.254.") && !result.contains(ip) {
                    result.append(ip)
                }
            }
        }
        ptr = current.pointee.ifa_next
    }
    return result
}

/// Manages a local `AnaLineRadioServer` headless C++20 child process when macOS hosts a room.
final class RadioMultiplayerHostProcess: @unchecked Sendable {
    private var process: Process?
    private(set) var boundPort: UInt16 = 0

    deinit {
        stop()
    }

    static func locateServerBinary() -> URL? {
        let fm = FileManager.default
        var candidates: [URL] = []

        if let execURL = Bundle.main.executableURL {
            candidates.append(execURL.deletingLastPathComponent().appendingPathComponent("AnaLineRadioServer"))
        }
        if let resURL = Bundle.main.resourceURL {
            candidates.append(resURL.appendingPathComponent("AnaLineRadioServer"))
        }
        let cwd = URL(fileURLWithPath: fm.currentDirectoryPath)
        candidates.append(cwd.appendingPathComponent("build/RadioServer/AnaLineRadioServer"))
        candidates.append(cwd.appendingPathComponent("Server/RadioServer/build/AnaLineRadioServer"))

        // Walk up from executable URL in case running from .build/debug or build/ANALINE.app/Contents/MacOS
        if let execURL = Bundle.main.executableURL {
            var dir = execURL.deletingLastPathComponent()
            for _ in 0..<5 {
                candidates.append(dir.appendingPathComponent("build/RadioServer/AnaLineRadioServer"))
                dir.deleteLastPathComponent()
            }
        }

        return candidates.first { fm.isExecutableFile(atPath: $0.path) }
    }

    func start(roomName: String, port: UInt16, password: String) async throws -> UInt16 {
        stop()
        guard let binary = Self.locateServerBinary() else {
            throw NSError(
                domain: "RadioMultiplayer",
                code: 404,
                userInfo: [NSLocalizedDescriptionKey: "AnaLineRadioServer binary not found. Build Server/RadioServer first."]
            )
        }

        let proc = Process()
        proc.executableURL = binary
        var args = ["--bind", "0.0.0.0", "--port", "\(port)", "--name", roomName]
        if !password.isEmpty {
            args.append(contentsOf: ["--password", password])
        }
        proc.arguments = args

        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        try proc.run()
        self.process = proc

        let bound = try await Task.detached(priority: .userInitiated) { () throws -> UInt16 in
            let handle = outPipe.fileHandleForReading
            var buffer = Data()
            let deadline = Date().addingTimeInterval(4.0)
            while Date() < deadline {
                let chunk = handle.availableData
                if chunk.isEmpty { break }
                buffer.append(chunk)
                if let text = String(data: buffer, encoding: .utf8),
                   let line = text.split(separator: "\n").first(where: { $0.hasPrefix("LISTENING ") }) {
                    let parts = line.split(separator: ":")
                    if let portStr = parts.last, let p = UInt16(portStr.trimmingCharacters(in: .whitespacesAndNewlines)) {
                        return p
                    }
                }
            }
            let errText = String(data: errPipe.fileHandleForReading.availableData, encoding: .utf8) ?? ""
            throw NSError(
                domain: "RadioMultiplayer",
                code: 500,
                userInfo: [NSLocalizedDescriptionKey: errText.isEmpty ? "Server failed to start listening." : errText]
            )
        }.value

        self.boundPort = bound
        return bound
    }

    func stop() {
        if let proc = process {
            if proc.isRunning {
                proc.terminate()
            }
            process = nil
        }
        boundPort = 0
    }
}

@MainActor
final class RadioMultiplayerManager: ObservableObject {
    enum LiveStreamKind: String {
        case mp3File = "MP3 Stream"
        case microphone = "Live Mic"
    }

    @Published private(set) var connected = false
    @Published private(set) var connecting = false
    @Published private(set) var hosting = false
    @Published private(set) var roomName = ""
    @Published private(set) var endpointDisplay = ""
    @Published private(set) var lanAddresses: [String] = []
    @Published private(set) var role: RadioMultiplayerRole = .participant
    @Published private(set) var clientId: UUID?
    @Published private(set) var clients: [RadioMultiplayerClientInfo] = []
    @Published private(set) var roomTransmitters: [UUID: RadioMultiplayerTransmitterDescriptor] = [:]
    @Published private(set) var roomInterferers: [UUID: RadioMultiplayerInterfererDescriptor] = [:]
    @Published private(set) var limits = RadioMultiplayerLimits()
    @Published private(set) var rttMs: Double = 0
    @Published private(set) var statusMessage = "Offline"
    @Published private(set) var errorMessage: String?
    @Published private(set) var liveStreamingTxID: UUID?
    @Published private(set) var liveStreamingKind: LiveStreamKind?

    private weak var model: RadioSceneModel?
    private let hostProcess = RadioMultiplayerHostProcess()
    private var urlSession: URLSession?
    private var webSocket: URLSessionWebSocketTask?
    private var httpBaseURL: URL?
    private var sessionToken = ""
    private var receiveTask: Task<Void, Never>?
    private var heartbeatTask: Task<Void, Never>?
    private var liveStreamTask: Task<Void, Never>?

    private var pendingRequests: [String: CheckedContinuation<Data, Error>] = [:]
    private var decoders: [UUID: RadioMultiplayerAudioDecoder] = [:]
    private var downloadedAssetForTx: [UUID: String] = [:] // txID -> "assetId:mode"
    private var savedLocalScene: RadioSceneSettings?
    private var applyingRemoteUpdate = false

    private var clockAnchorDate: Date?
    private var clockAnchorServerSample: Int64 = 0
    private var txPatchTasks: [UUID: Task<Void, Never>] = [:]
    private var rxInterestTask: Task<Void, Never>?
    private var envUpdateTask: Task<Void, Never>?

    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init() {}

    func attach(to model: RadioSceneModel) {
        self.model = model
    }

    var estimatedServerSample: Int64 {
        guard let anchor = clockAnchorDate else {
            return RadioMultiplayerProtocol.utcServerSample()
        }
        let elapsed = Date().timeIntervalSince(anchor)
        return clockAnchorServerSample + Int64((elapsed * 48_000.0).rounded())
    }

    func isOwnedTX(_ id: UUID) -> Bool {
        guard connected, let clientId, let desc = roomTransmitters[id] else { return false }
        return desc.ownerClientId == clientId
    }

    func isRemoteTX(_ id: UUID) -> Bool {
        guard connected, let clientId, let desc = roomTransmitters[id] else { return false }
        return desc.ownerClientId != clientId
    }

    func ownerLabel(for id: UUID) -> String? {
        guard connected, let desc = roomTransmitters[id] else { return nil }
        if desc.ownerClientId == clientId { return "ME" }
        if !desc.label.isEmpty { return desc.label }
        return clients.first(where: { $0.clientId == desc.ownerClientId })?.clientName ?? "REMOTE"
    }

    // MARK: - Host & Join

    func hostRoom(name: String, port: UInt16, password: String, operatorName: String) {
        guard !connecting else { return }
        disconnect()
        connecting = true
        errorMessage = nil
        statusMessage = "Starting server…"

        Task {
            do {
                let boundPort = try await hostProcess.start(roomName: name.isEmpty ? "Ana-LIne Room" : name, port: port, password: password)
                hosting = true
                lanAddresses = radioMultiplayerLocalIPv4Addresses().map { "\($0):\(boundPort)" }
                try await connectInternal(
                    address: "127.0.0.1:\(boundPort)",
                    operatorName: operatorName.isEmpty ? (Host.current().localizedName ?? "Mac") : operatorName,
                    password: password
                )
            } catch {
                hostProcess.stop()
                hosting = false
                connecting = false
                errorMessage = error.localizedDescription
                statusMessage = "Failed to host"
            }
        }
    }

    func joinRoom(address: String, operatorName: String, password: String) {
        guard !connecting else { return }
        disconnect()
        connecting = true
        errorMessage = nil
        statusMessage = "Connecting…"

        Task {
            do {
                hosting = false
                lanAddresses = []
                try await connectInternal(
                    address: address.trimmingCharacters(in: .whitespacesAndNewlines),
                    operatorName: operatorName.isEmpty ? (Host.current().localizedName ?? "Mac") : operatorName,
                    password: password
                )
            } catch {
                disconnect()
                errorMessage = error.localizedDescription
                statusMessage = "Connection failed"
            }
        }
    }

    func disconnect() {
        stopLiveStream()
        receiveTask?.cancel(); receiveTask = nil
        heartbeatTask?.cancel(); heartbeatTask = nil
        rxInterestTask?.cancel(); rxInterestTask = nil
        envUpdateTask?.cancel(); envUpdateTask = nil
        for (_, task) in txPatchTasks { task.cancel() }
        txPatchTasks.removeAll()

        for (_, cont) in pendingRequests {
            cont.resume(throwing: CancellationError())
        }
        pendingRequests.removeAll()

        webSocket?.cancel(with: .normalClosure, reason: nil)
        webSocket = nil
        urlSession?.invalidateAndCancel()
        urlSession = nil
        hostProcess.stop()

        let wasConnected = connected
        connected = false
        connecting = false
        hosting = false
        roomName = ""
        endpointDisplay = ""
        lanAddresses = []
        role = .participant
        clientId = nil
        sessionToken = ""
        httpBaseURL = nil
        clients = []
        roomTransmitters = [:]
        roomInterferers = [:]
        downloadedAssetForTx.removeAll()
        decoders.removeAll()
        clockAnchorDate = nil
        rttMs = 0
        statusMessage = "Offline"

        if let model {
            model.multiplayerStreamBuffer.clearAll()
            model.setMultiplayerClock(offsetSamples: 0, sourceStarts: [:])
            if wasConnected, let saved = savedLocalScene {
                applyingRemoteUpdate = true
                model.applyMultiplayerScene(saved)
                applyingRemoteUpdate = false
            }
        }
        savedLocalScene = nil
    }

    // MARK: - Internal Connection & Handshake

    private func connectInternal(address: String, operatorName: String, password: String) async throws {
        let (wsURL, httpURL, display) = try Self.parseEndpoint(address)
        endpointDisplay = display
        httpBaseURL = httpURL

        let config = URLSessionConfiguration.default
        config.waitsForConnectivity = false
        let session = URLSession(configuration: config)
        urlSession = session

        let ws = session.webSocketTask(with: wsURL, protocols: [RadioMultiplayerProtocol.subprotocol])
        ws.maximumMessageSize = 2 * 1024 * 1024
        webSocket = ws
        ws.resume()

        receiveTask = Task { [weak self] in
            await self?.receiveLoop()
        }

        let hello = RadioMultiplayerHelloPayload(
            protocolVersion: RadioMultiplayerProtocol.version,
            clientName: operatorName,
            platform: .macos,
            roomPassword: password.isEmpty ? nil : password
        )
        let welcomeRaw = try await sendRequest(type: "hello", payload: hello)
        let welcomeEnv = try decoder.decode(RadioMultiplayerEnvelope<RadioMultiplayerWelcomePayload>.self, from: welcomeRaw)
        let welcome = welcomeEnv.payload

        if let model, savedLocalScene == nil {
            savedLocalScene = model.settings
        }

        clientId = welcome.clientId
        role = welcome.role
        sessionToken = welcome.sessionToken
        roomName = welcome.roomName
        limits = welcome.limits
        clients = welcome.clients
        roomTransmitters = Dictionary(uniqueKeysWithValues: welcome.transmitters.map { ($0.id, $0) })
        roomInterferers = Dictionary(uniqueKeysWithValues: welcome.interferers.map { ($0.id, $0) })

        clockAnchorDate = Date()
        clockAnchorServerSample = welcome.serverSample
        connected = true
        connecting = false
        statusMessage = "Connected · \(welcome.roomName)"

        if let model {
            applyRoomStateToModel(environment: welcome.environment)
            for desc in welcome.transmitters {
                scheduleRemoteAssetLoadIfNeeded(desc)
            }
            if !model.clock.playing {
                model.play()
            }
        }

        // Initial 3x SNTP clock sync
        await syncClock(samples: 3)
        sendRxInterestNow()

        heartbeatTask = Task { [weak self] in
            var tick = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard let self, self.connected else { break }
                tick += 1
                if tick % 3 == 0 {
                    await self.syncClock(samples: 1)
                } else {
                    try? await self.sendEnvelope(RadioMultiplayerEnvelope(type: "ping", payload: RadioMultiplayerEmptyPayload()))
                }
            }
        }
    }

    private static func parseEndpoint(_ raw: String) throws -> (ws: URL, http: URL, display: String) {
        var str = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !str.isEmpty else {
            throw NSError(domain: "RadioMultiplayer", code: 400, userInfo: [NSLocalizedDescriptionKey: "Enter a room address such as 192.168.1.10:19840."])
        }
        if !str.contains("://") {
            let hasPort = str.hasPrefix("[") ? str.contains("]:") : str.contains(":")
            str = "ws://" + str + (hasPort ? "" : ":\(RadioMultiplayerProtocol.defaultPort)")
        }
        guard var comps = URLComponents(string: str),
              let scheme = comps.scheme?.lowercased(), (scheme == "ws" || scheme == "wss"),
              let host = comps.host, !host.isEmpty else {
            throw NSError(domain: "RadioMultiplayer", code: 400, userInfo: [NSLocalizedDescriptionKey: "Invalid room address: \(raw)"])
        }
        let port = comps.port ?? Int(RadioMultiplayerProtocol.defaultPort)
        comps.port = port
        comps.path = "/ws"
        comps.query = nil
        comps.fragment = nil
        guard let wsURL = comps.url else {
            throw NSError(domain: "RadioMultiplayer", code: 400, userInfo: [NSLocalizedDescriptionKey: "Invalid WebSocket URL."])
        }
        var httpComps = comps
        httpComps.scheme = (scheme == "wss") ? "https" : "http"
        httpComps.path = ""
        guard let httpURL = httpComps.url else {
            throw NSError(domain: "RadioMultiplayer", code: 400, userInfo: [NSLocalizedDescriptionKey: "Invalid HTTP URL."])
        }
        return (wsURL, httpURL, "\(host):\(port)")
    }

    // MARK: - Clock Sync

    private func syncClock(samples: Int) async {
        var bestRtt = Double.infinity
        var bestSample: Int64?
        var bestDate: Date?

        for _ in 0..<max(1, samples) {
            let t0 = RadioMultiplayerProtocol.unixTimeMs()
            let reqStart = Date()
            do {
                let raw = try await sendRequest(type: "clock_ping", payload: RadioMultiplayerClockPingPayload(t0: t0))
                let pong = try decoder.decode(RadioMultiplayerEnvelope<RadioMultiplayerClockPongPayload>.self, from: raw).payload
                let t3 = RadioMultiplayerProtocol.unixTimeMs()
                let rtt = max(0.0, Double((t3 - pong.t0) - (pong.t2 - pong.t1)))
                if rtt < bestRtt {
                    bestRtt = rtt
                    bestSample = pong.serverSample + Int64(((rtt * 0.5) * 48.0).rounded())
                    bestDate = Date()
                }
            } catch {
                break
            }
            let _ = reqStart
        }

        if let bestSample, let bestDate {
            rttMs = bestRtt
            clockAnchorDate = bestDate
            clockAnchorServerSample = bestSample
            updateModelClockOffset()
        }
    }

    private func updateModelClockOffset() {
        guard let model else { return }
        let localCursor = Int64((model.clock.seconds * 48_000.0).rounded())
        let offset = estimatedServerSample - localCursor
        var starts: [UUID: Int64] = [:]
        for (id, desc) in roomTransmitters {
            if desc.source.startSample > 0 {
                starts[id] = desc.source.startSample
            }
        }
        model.setMultiplayerClock(offsetSamples: offset, sourceStarts: starts)
    }

    // MARK: - Receive Loop

    private func receiveLoop() async {
        while !Task.isCancelled, let ws = webSocket {
            do {
                let msg = try await ws.receive()
                switch msg {
                case .string(let text):
                    if let data = text.data(using: .utf8) {
                        handleIncomingText(data)
                    }
                case .data(let data):
                    handleIncomingBinary(data)
                @unknown default:
                    break
                }
            } catch {
                if !Task.isCancelled && (connected || connecting) {
                    errorMessage = error.localizedDescription
                    disconnect()
                }
                return
            }
        }
    }

    private func handleIncomingText(_ data: Data) {
        guard let header = try? decoder.decode(RadioMultiplayerEnvelopeHeader.self, from: data) else { return }

        if let reqId = header.reqId, let cont = pendingRequests.removeValue(forKey: reqId) {
            if header.type == "error",
               let errEnv = try? decoder.decode(RadioMultiplayerEnvelope<RadioMultiplayerErrorPayload>.self, from: data) {
                cont.resume(throwing: NSError(
                    domain: "RadioMultiplayer",
                    code: 1,
                    userInfo: [NSLocalizedDescriptionKey: "\(errEnv.payload.code.rawValue): \(errEnv.payload.message)"]
                ))
            } else {
                cont.resume(returning: data)
            }
            if header.type == "welcome" || header.type == "clock_pong" || header.type == "pong" || header.type == "error" {
                return
            }
        }

        switch header.type {
        case "tx_upsert":
            if let env = try? decoder.decode(RadioMultiplayerEnvelope<RadioMultiplayerTransmitterDescriptor>.self, from: data) {
                let desc = env.payload
                roomTransmitters[desc.id] = desc
                applyRoomStateToModel(environment: nil)
                scheduleRemoteAssetLoadIfNeeded(desc)
            }
        case "tx_patch":
            if let env = try? decoder.decode(RadioMultiplayerEnvelope<RadioMultiplayerTxPatchRequest>.self, from: data) {
                let p = env.payload
                if var existing = roomTransmitters[p.id] {
                    if let lbl = p.patch.label { existing.label = lbl }
                    p.patch.tx?.apply(to: &existing.tx)
                    p.patch.source?.apply(to: &existing.source)
                    if let rev = p.revision { existing.revision = rev }
                    roomTransmitters[p.id] = existing
                    applyRoomStateToModel(environment: nil)
                    scheduleRemoteAssetLoadIfNeeded(existing)
                }
            }
        case "tx_remove":
            if let env = try? decoder.decode(RadioMultiplayerEnvelope<RadioMultiplayerTxRemovePayload>.self, from: data) {
                let id = env.payload.id
                roomTransmitters.removeValue(forKey: id)
                downloadedAssetForTx.removeValue(forKey: id)
                decoders.removeValue(forKey: id)
                if liveStreamingTxID == id { stopLiveStream() }
                applyRoomStateToModel(environment: nil)
            }
        case "env_update":
            if let env = try? decoder.decode(RadioMultiplayerEnvelope<RadioMultiplayerEnvironmentState>.self, from: data) {
                applyRoomStateToModel(environment: env.payload)
            }
        case "interferer_upsert":
            if let env = try? decoder.decode(RadioMultiplayerEnvelope<RadioMultiplayerInterfererDescriptor>.self, from: data) {
                roomInterferers[env.payload.id] = env.payload
                applyRoomStateToModel(environment: nil)
            }
        case "interferer_remove":
            if let env = try? decoder.decode(RadioMultiplayerEnvelope<RadioMultiplayerInterfererRemovePayload>.self, from: data) {
                roomInterferers.removeValue(forKey: env.payload.id)
                applyRoomStateToModel(environment: nil)
            }
        case "client_joined":
            if let env = try? decoder.decode(RadioMultiplayerEnvelope<RadioMultiplayerClientJoinedPayload>.self, from: data) {
                let c = env.payload.client
                if !clients.contains(where: { $0.clientId == c.clientId }) {
                    clients.append(c)
                }
            }
        case "client_left":
            if let env = try? decoder.decode(RadioMultiplayerEnvelope<RadioMultiplayerClientLeftPayload>.self, from: data) {
                let p = env.payload
                clients.removeAll { $0.clientId == p.clientId }
                for id in p.removedTxIds {
                    roomTransmitters.removeValue(forKey: id)
                    downloadedAssetForTx.removeValue(forKey: id)
                    decoders.removeValue(forKey: id)
                }
                for id in p.removedInterfererIds {
                    roomInterferers.removeValue(forKey: id)
                }
                if let promoted = p.hostClientId {
                    if promoted == clientId { role = .host }
                    for i in clients.indices where clients[i].clientId == promoted {
                        clients[i].role = .host
                    }
                }
                applyRoomStateToModel(environment: nil)
            }
        case "error":
            if let env = try? decoder.decode(RadioMultiplayerEnvelope<RadioMultiplayerErrorPayload>.self, from: data) {
                errorMessage = "\(env.payload.code.rawValue): \(env.payload.message)"
            }
        default:
            break
        }
    }

    private func handleIncomingBinary(_ data: Data) {
        guard let frame = RadioMultiplayerLiveAudioFrame.decode(data),
              let model else { return }
        let dec = decoders[frame.txId] ?? {
            let created = RadioMultiplayerAudioDecoder()
            decoders[frame.txId] = created
            return created
        }()
        if let decoded = dec.decode(frame) {
            model.multiplayerStreamBuffer.enqueue(
                txID: frame.txId,
                left: decoded.left,
                right: decoded.right,
                reset: decoded.reset
            )
        }
    }

    // MARK: - Applying Room State to Local RadioSceneModel

    private func applyRoomStateToModel(environment: RadioMultiplayerEnvironmentState?) {
        guard let model else { return }
        applyingRemoteUpdate = true
        defer { applyingRemoteUpdate = false }

        var next = model.settings
        if let environment {
            environment.apply(to: &next)
        }

        let allTx = Array(roomTransmitters.values).sorted { $0.id.uuidString < $1.id.uuidString }
        let activeTx = RadioMultiplayerSlotMapper.selectActiveTransmitters(
            from: allTx,
            ownedBy: clientId ?? UUID(),
            receivers: next.receivers
        )

        var slots = activeTx.map(\.tx)
        let defaults = RadioSceneSettings.defaultScene().transmitters
        while slots.count < RadioSceneSettings.transmitterSlots {
            var placeholder = defaults[slots.count]
            placeholder.enabled = false
            slots.append(placeholder)
        }
        next.transmitters = slots
        next.interferers = Array(roomInterferers.values)
            .sorted { $0.id.uuidString < $1.id.uuidString }
            .prefix(RadioSceneSettings.interfererSlots)
            .map(\.interferer)

        // Update active live streams in streamBuffer
        let liveIDs = Set(activeTx.filter { $0.source.kind == .liveAudio }.map(\.id))
        model.multiplayerStreamBuffer.setActiveStreams(liveIDs)

        model.applyMultiplayerScene(next)
        updateModelClockOffset()
    }

    // MARK: - Outbound Control Actions

    func publishNewTX(mode: RadioSceneMode = .fm, carrierHz: Double? = nil) {
        guard connected, let model else { return }
        var tx = RadioSceneTX()
        tx.enabled = true
        tx.mode = mode
        tx.carrierHz = carrierHz ?? model.settings.receivers.first?.tuningHz ?? RadioSceneSettings.defaultFrequencyHz
        tx.powerDBm = RadioRFCalibration.defaultTXPowerDBm
        tx.toneHz = 440 + Double(roomTransmitters.count * 110)

        let source = RadioMultiplayerTxSourceDescriptor(
            kind: Self.defaultSourceKind(for: mode),
            revision: 1,
            startSample: estimatedServerSample
        )
        let label = clients.first(where: { $0.clientId == clientId })?.clientName ?? "Mac TX"
        let req = RadioMultiplayerTxUpsertRequest(id: tx.id, label: label, tx: tx, source: source)
        Task {
            do {
                _ = try await sendRequest(type: "tx_upsert", payload: req)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func unpublishTX(_ id: UUID) {
        guard connected else { return }
        if liveStreamingTxID == id { stopLiveStream() }
        Task {
            do {
                _ = try await sendRequest(type: "tx_remove", payload: RadioMultiplayerTxRemovePayload(id: id))
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func onLocalTXEdited(_ tx: RadioSceneTX) {
        guard connected, !applyingRemoteUpdate else { return }
        guard let existing = roomTransmitters[tx.id], existing.ownerClientId == clientId else { return }

        var updated = existing
        updated.tx = tx
        roomTransmitters[tx.id] = updated

        txPatchTasks[tx.id]?.cancel()
        txPatchTasks[tx.id] = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(40)) // ~25 Hz coalesce
            guard !Task.isCancelled, let self, self.connected, let latest = self.roomTransmitters[tx.id] else { return }
            let req = RadioMultiplayerTxUpsertRequest(id: latest.id, label: latest.label, tx: latest.tx, source: latest.source)
            try? await self.sendEnvelope(RadioMultiplayerEnvelope(type: "tx_upsert", payload: req))
        }
    }

    func onLocalEnvironmentEdited(_ settings: RadioSceneSettings) {
        guard connected, !applyingRemoteUpdate, role == .host else { return }
        envUpdateTask?.cancel()
        envUpdateTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(50))
            guard !Task.isCancelled, let self, self.connected else { return }
            let env = RadioMultiplayerEnvironmentState(from: settings)
            try? await self.sendEnvelope(RadioMultiplayerEnvelope(type: "env_update", payload: env))
        }
    }

    func onLocalRXTuningChanged(_ receivers: [RadioSceneRX]) {
        guard connected else { return }
        rxInterestTask?.cancel()
        rxInterestTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(100)) // 10 Hz coalesce
            guard !Task.isCancelled, let self, self.connected else { return }
            self.sendRxInterestNow()
            self.applyRoomStateToModel(environment: nil)
        }
    }

    private func sendRxInterestNow() {
        guard connected, let model else { return }
        var windows = model.settings.receivers.map {
            RadioMultiplayerRxInterestWindow(centerHz: $0.tuningHz, halfSpanHz: 420_000.0)
        }
        if model.settings.panoramaProbe.enabled {
            windows.append(RadioMultiplayerRxInterestWindow(centerHz: model.settings.panoramaProbe.centerHz, halfSpanHz: 420_000.0))
        }
        let payload = RadioMultiplayerRxInterestPayload(windows: windows)
        Task {
            try? await sendEnvelope(RadioMultiplayerEnvelope(type: "rx_interest", payload: payload))
        }
    }

    // MARK: - Asset Upload & Download

    func onLocalMediaLoaded(txID: UUID, url: URL, kind: RadioSessionDocument.SourceKind, durationSeconds: Double) {
        guard connected, !applyingRemoteUpdate,
              let existing = roomTransmitters[txID], existing.ownerClientId == clientId else { return }
        if liveStreamingTxID == txID { stopLiveStream() }

        Task {
            do {
                let mime = Self.mimeType(for: url, kind: kind)
                let assetId = try await uploadAsset(url: url, mime: mime)
                let startSample = estimatedServerSample
                var updated = existing
                updated.source = RadioMultiplayerTxSourceDescriptor(
                    kind: kind == .sstvImage ? .assetImage : .assetAudio,
                    revision: existing.source.revision + 1,
                    startSample: startSample,
                    assetId: assetId,
                    mime: mime,
                    loop: true,
                    durationSeconds: durationSeconds,
                    seekOffsetSeconds: 0
                )
                roomTransmitters[txID] = updated
                downloadedAssetForTx[txID] = "\(assetId):\(updated.tx.parameters.sstv.sstvMode.rawValue)"
                updateModelClockOffset()
                let req = RadioMultiplayerTxUpsertRequest(id: updated.id, label: updated.label, tx: updated.tx, source: updated.source)
                _ = try await sendRequest(type: "tx_upsert", payload: req)
            } catch {
                errorMessage = "Asset upload failed: \(error.localizedDescription)"
            }
        }
    }

    func onLocalSourceCleared(txID: UUID) {
        guard connected, !applyingRemoteUpdate,
              var existing = roomTransmitters[txID], existing.ownerClientId == clientId else { return }
        if liveStreamingTxID == txID { stopLiveStream() }
        existing.source = RadioMultiplayerTxSourceDescriptor(
            kind: Self.defaultSourceKind(for: existing.tx.mode),
            revision: existing.source.revision + 1,
            startSample: estimatedServerSample
        )
        roomTransmitters[txID] = existing
        downloadedAssetForTx.removeValue(forKey: txID)
        Task {
            let req = RadioMultiplayerTxUpsertRequest(id: existing.id, label: existing.label, tx: existing.tx, source: existing.source)
            try? await sendEnvelope(RadioMultiplayerEnvelope(type: "tx_upsert", payload: req))
        }
    }

    private func uploadAsset(url: URL, mime: String) async throws -> String {
        guard let httpBaseURL else {
            throw NSError(domain: "RadioMultiplayer", code: 400, userInfo: [NSLocalizedDescriptionKey: "Not connected."])
        }
        let data = try Data(contentsOf: url)
        let maxBytes = mime.hasPrefix("image/") ? min(limits.maxAssetBytes, 8 * 1024 * 1024) : limits.maxAssetBytes
        guard !data.isEmpty, data.count <= maxBytes else {
            throw NSError(domain: "RadioMultiplayer", code: 413, userInfo: [NSLocalizedDescriptionKey: "File exceeds room size limit."])
        }
        let expectedHash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()

        var req = URLRequest(url: httpBaseURL.appendingPathComponent("api/v1/assets"))
        req.httpMethod = "POST"
        req.setValue("Bearer \(sessionToken)", forHTTPHeaderField: "Authorization")
        req.setValue(mime, forHTTPHeaderField: "Content-Type")
        req.httpBody = data

        let (respData, resp) = try await URLSession.shared.data(for: req)
        guard let httpResp = resp as? HTTPURLResponse, httpResp.statusCode == 200 else {
            throw NSError(domain: "RadioMultiplayer", code: 500, userInfo: [NSLocalizedDescriptionKey: "Server rejected asset upload."])
        }
        let uploaded = try decoder.decode(RadioMultiplayerAssetUploadResponse.self, from: respData)
        guard uploaded.assetId.lowercased() == expectedHash else {
            throw NSError(domain: "RadioMultiplayer", code: 500, userInfo: [NSLocalizedDescriptionKey: "Asset SHA-256 mismatch."])
        }
        return uploaded.assetId.lowercased()
    }

    private func scheduleRemoteAssetLoadIfNeeded(_ desc: RadioMultiplayerTransmitterDescriptor) {
        guard desc.source.kind == .assetAudio || desc.source.kind == .assetImage,
              let assetId = desc.source.assetId?.lowercased(), assetId.count == 64 else { return }
        let cacheKey = "\(assetId):\(desc.tx.parameters.sstv.sstvMode.rawValue)"
        guard downloadedAssetForTx[desc.id] != cacheKey else { return }
        downloadedAssetForTx[desc.id] = cacheKey

        let mime = desc.source.mime ?? (desc.source.kind == .assetImage ? "image/png" : "audio/mpeg")
        let sstvMode = desc.tx.parameters.sstv.sstvMode
        let txID = desc.id
        let startSample = desc.source.startSample

        Task {
            do {
                let localURL = try await downloadAsset(assetId: assetId, mime: mime)
                guard connected, roomTransmitters[txID] != nil, let model else { return }
                if desc.source.kind == .assetAudio {
                    let stereo = try await Task.detached { try RadioAudioFile.readStereo(localURL) }.value
                    applyingRemoteUpdate = true
                    model.setMultiplayerRemoteClip(
                        txID,
                        samples: stereo.left,
                        rightSamples: stereo.right,
                        startSample: startSample,
                        name: "Remote Audio"
                    )
                    applyingRemoteUpdate = false
                } else {
                    let pcm = try await Task.detached { () throws -> [Float] in
                        let data = try Data(contentsOf: localURL)
                        let w = sstvMode.width, h = sstvMode.height
                        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
                              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                        else { throw CocoaError(.fileReadCorruptFile) }
                        ctx.setFillColor(CGColor(gray: 0, alpha: 1))
                        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
                        let scale = min(Double(w) / Double(image.width), Double(h) / Double(image.height))
                        let rw = Double(image.width) * scale, rh = Double(image.height) * scale
                        ctx.interpolationQuality = .high
                        ctx.draw(image, in: CGRect(x: (Double(w) - rw) / 2, y: (Double(h) - rh) / 2, width: rw, height: rh))
                        guard let ptr = ctx.data?.assumingMemoryBound(to: UInt8.self) else {
                            throw CocoaError(.coderInvalidValue)
                        }
                        var rgb = [SIMD3<Float>]()
                        rgb.reserveCapacity(w * h)
                        for i in 0..<(w * h) {
                            rgb.append(SIMD3(Float(ptr[i * 4]) / 255, Float(ptr[i * 4 + 1]) / 255, Float(ptr[i * 4 + 2]) / 255))
                        }
                        return RadioSSTVCodec.synthesizeLoopPCM(frame: SSTVFrame(rgb: rgb, mode: sstvMode))
                    }.value
                    applyingRemoteUpdate = true
                    model.setMultiplayerRemoteClip(txID, samples: pcm, rightSamples: nil, startSample: startSample, name: "Remote SSTV")
                    applyingRemoteUpdate = false
                }
            } catch {
                downloadedAssetForTx.removeValue(forKey: txID)
                errorMessage = "Remote media failed: \(error.localizedDescription)"
            }
        }
    }

    private func downloadAsset(assetId: String, mime: String) async throws -> URL {
        guard let httpBaseURL else {
            throw NSError(domain: "RadioMultiplayer", code: 400, userInfo: [NSLocalizedDescriptionKey: "Not connected."])
        }
        let cacheDir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
            .appendingPathComponent("AnaLine/RadioAssets", isDirectory: true)
        try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        let ext = Self.fileExtension(for: mime)
        let target = cacheDir.appendingPathComponent("\(assetId).\(ext)")

        if FileManager.default.fileExists(atPath: target.path),
           let existing = try? Data(contentsOf: target) {
            let hash = SHA256.hash(data: existing).map { String(format: "%02x", $0) }.joined()
            if hash == assetId { return target }
        }

        var req = URLRequest(url: httpBaseURL.appendingPathComponent("api/v1/assets/\(assetId)"))
        req.httpMethod = "GET"
        req.setValue("Bearer \(sessionToken)", forHTTPHeaderField: "Authorization")

        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let httpResp = resp as? HTTPURLResponse, httpResp.statusCode == 200 else {
            throw NSError(domain: "RadioMultiplayer", code: 404, userInfo: [NSLocalizedDescriptionKey: "Asset download failed."])
        }
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard hash == assetId else {
            throw NSError(domain: "RadioMultiplayer", code: 500, userInfo: [NSLocalizedDescriptionKey: "Downloaded asset failed SHA-256 check."])
        }
        try data.write(to: target, options: .atomic)
        return target
    }

    // MARK: - Live Audio Streaming (MP3 File & Microphone)

    private final class SequenceBox: @unchecked Sendable {
        var value: UInt32 = 0
        func next() -> UInt32 {
            let v = value
            value &+= 1
            return v
        }
    }

    func startLiveMP3Stream(txID: UUID, url: URL) {
        guard connected, var desc = roomTransmitters[txID], desc.ownerClientId == clientId else { return }
        stopLiveStream()

        desc.source = RadioMultiplayerTxSourceDescriptor(
            kind: .liveAudio,
            revision: desc.source.revision + 1,
            startSample: estimatedServerSample,
            codec: .mp3,
            sampleRate: 48_000,
            channels: 2,
            bitrateKbps: 128
        )
        roomTransmitters[txID] = desc
        liveStreamingTxID = txID
        liveStreamingKind = .mp3File
        applyRoomStateToModel(environment: nil)

        liveStreamTask = Task { [weak self] in
            guard let self else { return }
            do {
                let req = RadioMultiplayerTxUpsertRequest(id: desc.id, label: desc.label, tx: desc.tx, source: desc.source)
                _ = try await self.sendRequest(type: "tx_upsert", payload: req)

                let localDecoder = RadioMultiplayerAudioDecoder()
                let seqBox = SequenceBox()
                try await RadioMultiplayerAudioSender.streamMP3File(url: url) { [weak self] payload, channels, _ in
                    guard let self else { return }
                    let seq = seqBox.next()
                    let flags: RadioMultiplayerLiveAudioFlags = [
                        channels == 2 ? .stereo : [],
                        seq == 0 ? .discontinuity : []
                    ]
                    let sample = await MainActor.run { self.estimatedServerSample }
                    let frame = RadioMultiplayerLiveAudioFrame(
                        codec: .mp3,
                        flags: flags,
                        txId: txID,
                        seq: seq,
                        serverSample: sample,
                        payload: payload
                    )
                    // Local loopback into our own DSP streamBuffer so host/sender can monitor locally too
                    if let decoded = localDecoder.decode(frame), let model = await MainActor.run(body: { self.model }) {
                        model.multiplayerStreamBuffer.enqueue(txID: txID, left: decoded.left, right: decoded.right, reset: decoded.reset)
                    }
                    try await self.sendBinary(frame.encode())
                }
            } catch {
                if !Task.isCancelled {
                    await MainActor.run {
                        self.errorMessage = "MP3 stream stopped: \(error.localizedDescription)"
                        self.stopLiveStream()
                    }
                }
            }
        }
    }

    func startLiveMicStream(txID: UUID) {
        guard connected, var desc = roomTransmitters[txID], desc.ownerClientId == clientId else { return }
        stopLiveStream()

        desc.source = RadioMultiplayerTxSourceDescriptor(
            kind: .liveAudio,
            revision: desc.source.revision + 1,
            startSample: estimatedServerSample,
            codec: .pcm16,
            sampleRate: 48_000,
            channels: 1,
            bitrateKbps: 768
        )
        roomTransmitters[txID] = desc
        liveStreamingTxID = txID
        liveStreamingKind = .microphone
        applyRoomStateToModel(environment: nil)

        liveStreamTask = Task { [weak self] in
            guard let self else { return }
            do {
                let req = RadioMultiplayerTxUpsertRequest(id: desc.id, label: desc.label, tx: desc.tx, source: desc.source)
                _ = try await self.sendRequest(type: "tx_upsert", payload: req)

                let seqBox = SequenceBox()
                try await RadioMultiplayerAudioSender.streamMicrophonePCM16 { [weak self] payload, channels, _ in
                    guard let self else { return }
                    let seq = seqBox.next()
                    let flags: RadioMultiplayerLiveAudioFlags = seq == 0 ? [.discontinuity] : []
                    let sample = await MainActor.run { self.estimatedServerSample }
                    let frame = RadioMultiplayerLiveAudioFrame(
                        codec: .pcm16,
                        flags: flags,
                        txId: txID,
                        seq: seq,
                        serverSample: sample,
                        payload: payload
                    )
                    if let model = await MainActor.run(body: { self.model }) {
                        model.multiplayerStreamBuffer.enqueuePCM16(txID: txID, pcm16LE: payload, channels: channels, reset: flags.contains(.discontinuity))
                    }
                    try await self.sendBinary(frame.encode())
                }
            } catch {
                if !Task.isCancelled {
                    await MainActor.run {
                        self.errorMessage = "Mic stream stopped: \(error.localizedDescription)"
                        self.stopLiveStream()
                    }
                }
            }
        }
    }

    func stopLiveStream() {
        liveStreamTask?.cancel()
        liveStreamTask = nil
        if let txID = liveStreamingTxID, connected, var desc = roomTransmitters[txID], desc.ownerClientId == clientId {
            desc.source = RadioMultiplayerTxSourceDescriptor(
                kind: Self.defaultSourceKind(for: desc.tx.mode),
                revision: desc.source.revision + 1,
                startSample: estimatedServerSample
            )
            roomTransmitters[txID] = desc
            let req = RadioMultiplayerTxUpsertRequest(id: desc.id, label: desc.label, tx: desc.tx, source: desc.source)
            Task {
                try? await sendEnvelope(RadioMultiplayerEnvelope(type: "tx_upsert", payload: req))
            }
            applyRoomStateToModel(environment: nil)
        }
        liveStreamingTxID = nil
        liveStreamingKind = nil
    }

    // MARK: - Wire Helpers

    private func sendRequest<P: Codable & Sendable>(type: String, payload: P) async throws -> Data {
        let reqId = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        let env = RadioMultiplayerEnvelope(type: type, reqId: reqId, payload: payload)
        return try await withCheckedThrowingContinuation { cont in
            pendingRequests[reqId] = cont
            Task {
                do {
                    try await sendEnvelope(env)
                } catch {
                    if let pending = pendingRequests.removeValue(forKey: reqId) {
                        pending.resume(throwing: error)
                    }
                }
            }
        }
    }

    private func sendEnvelope<P: Codable & Sendable>(_ envelope: RadioMultiplayerEnvelope<P>) async throws {
        guard let ws = webSocket else {
            throw NSError(domain: "RadioMultiplayer", code: 503, userInfo: [NSLocalizedDescriptionKey: "WebSocket not connected."])
        }
        let data = try encoder.encode(envelope)
        guard let text = String(data: data, encoding: .utf8) else { return }
        try await ws.send(.string(text))
    }

    private func sendBinary(_ data: Data) async throws {
        guard let ws = webSocket else { return }
        try await ws.send(.data(data))
    }

    private static func defaultSourceKind(for mode: RadioSceneMode) -> RadioMultiplayerSourceKind {
        switch mode {
        case .cw, .rtty, .psk31, .psk63, .psk125, .ft8, .aprs, .pocsag, .c4fm, .lora,
             .ft4, .wspr, .jt65, .jt9, .js8, .olivia, .contestia, .mfsk16, .mt63, .hellschreiber, .thor, .dominoex:
            return .text
        default:
            return .tone
        }
    }

    private static func mimeType(for url: URL, kind: RadioSessionDocument.SourceKind) -> String {
        switch url.pathExtension.lowercased() {
        case "mp3": "audio/mpeg"
        case "wav": "audio/wav"
        case "ogg": "audio/ogg"
        case "flac": "audio/flac"
        case "m4a": "audio/mp4"
        case "aac": "audio/aac"
        case "aif", "aiff": "audio/aiff"
        case "png": "image/png"
        case "jpg", "jpeg": "image/jpeg"
        case "bmp": "image/bmp"
        case "webp": "image/webp"
        default: kind == .sstvImage ? "image/png" : "audio/wav"
        }
    }

    private static func fileExtension(for mime: String) -> String {
        switch mime.lowercased() {
        case "audio/mpeg": "mp3"
        case "audio/ogg": "ogg"
        case "audio/flac": "flac"
        case "audio/mp4": "m4a"
        case "audio/aac": "aac"
        case "audio/aiff": "aiff"
        case "image/jpeg": "jpg"
        case "image/png": "png"
        case "image/bmp": "bmp"
        case "image/webp": "webp"
        default: "wav"
        }
    }
}
