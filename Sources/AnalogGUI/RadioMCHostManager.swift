import Foundation
import AppKit
import AnalogCore

struct MCBridgeWorldState: Codable, Identifiable, Equatable {
    let worldId: String
    let dimension: String
    let worldName: String
    let seed: Int64?
    let seaLevel: Int
    let minY: Int
    let maxY: Int
    let revision: Int

    var id: String { "\(worldId)|\(dimension)" }
}

struct MCBridgeDevicePos: Codable, Equatable {
    let x: Int
    let y: Int
    let z: Int
}

enum MCBridgeAnyJSON: Codable, Equatable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case null

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() {
            self = .null
        } else if let b = try? c.decode(Bool.self) {
            self = .bool(b)
        } else if let d = try? c.decode(Double.self) {
            self = .number(d)
        } else if let s = try? c.decode(String.self) {
            self = .string(s)
        } else {
            self = .null
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let s): try c.encode(s)
        case .number(let d): try c.encode(d)
        case .bool(let b): try c.encode(b)
        case .null: try c.encodeNil()
        }
    }

    var stringValue: String? {
        if case .string(let s) = self { return s }
        return nil
    }

    var doubleValue: Double? {
        if case .number(let d) = self { return d }
        return nil
    }

    var boolValue: Bool? {
        if case .bool(let b) = self { return b }
        return nil
    }
}

struct MCBridgeDeviceState: Codable, Identifiable, Equatable {
    let deviceId: String
    let worldId: String
    let dimension: String
    let kind: String
    let pos: MCBridgeDevicePos
    let revision: Int
    let state: [String: MCBridgeAnyJSON]?

    var id: String { deviceId }

    var uuid: UUID? { UUID(uuidString: deviceId) }
    var frequencyHz: Double { state?["frequencyHz"]?.doubleValue ?? RadioSceneSettings.defaultFrequencyHz }
    var powerDbm: Float { Float(state?["powerDbm"]?.doubleValue ?? Double(RadioRFCalibration.defaultTXPowerDBm)) }
    var gainDb: Float { Float(state?["gainDb"]?.doubleValue ?? Double(RadioRFCalibration.defaultRXGainDB)) }
    var modeName: String { state?["mode"]?.stringValue ?? RadioSceneMode.fm.rawValue }
    var antennaTypeName: String { state?["antennaType"]?.stringValue ?? RadioAntennaType.isotropic.rawValue }
    var azimuthDeg: Double { state?["azimuthDeg"]?.doubleValue ?? 0.0 }
    var elevationDeg: Double { state?["elevationDeg"]?.doubleValue ?? 0.0 }
    var antennaGainDbi: Double? { state?["antennaGainDbi"]?.doubleValue }
    var powered: Bool { state?["powered"]?.boolValue ?? true }
    var ptt: Bool { state?["ptt"]?.boolValue ?? false }
}

private struct MCBridgeServerSnapshot: Codable {
    let serverVersion: String
    let subprotocol: String
    let sessions: Int
    let world: MCBridgeWorldState?
    let worlds: [MCBridgeWorldState]
    let devices: [MCBridgeDeviceState]
}

/// Manages a local `AnaLineBridgeServer` Rust child process for ANA-LINE Radio's MC Host mode.
final class RadioMCHostProcess: @unchecked Sendable {
    private var process: Process?
    private(set) var boundPort: UInt16 = 0

    deinit {
        stop()
    }

    static func locateServerBinary() -> URL? {
        let fm = FileManager.default
        var candidates: [URL] = []

        if let execURL = Bundle.main.executableURL {
            let macOSDir = execURL.deletingLastPathComponent()
            candidates.append(macOSDir.appendingPathComponent("AnaLineBridgeServer"))
            candidates.append(macOSDir.appendingPathComponent("analine-bridge-server"))
        }
        if let resURL = Bundle.main.resourceURL {
            candidates.append(resURL.appendingPathComponent("AnaLineBridgeServer"))
        }

        let cwd = URL(fileURLWithPath: fm.currentDirectoryPath)
        candidates.append(cwd.appendingPathComponent("build/BridgeServer/AnaLineBridgeServer"))
        candidates.append(cwd.appendingPathComponent("Server/BridgeServer/target/release/analine-bridge-server"))
        candidates.append(cwd.appendingPathComponent("Server/BridgeServer/target/debug/analine-bridge-server"))

        if let execURL = Bundle.main.executableURL {
            var dir = execURL.deletingLastPathComponent()
            for _ in 0..<6 {
                candidates.append(dir.appendingPathComponent("build/BridgeServer/AnaLineBridgeServer"))
                candidates.append(dir.appendingPathComponent("Server/BridgeServer/target/release/analine-bridge-server"))
                candidates.append(dir.appendingPathComponent("Server/BridgeServer/target/debug/analine-bridge-server"))
                dir.deleteLastPathComponent()
            }
        }

        return candidates.first { fm.isExecutableFile(atPath: $0.path) }
    }

    func start(bindAddress: String, port: UInt16, authToken: String) async throws -> UInt16 {
        stop()
        guard let binary = Self.locateServerBinary() else {
            throw NSError(
                domain: "RadioMCHost",
                code: 404,
                userInfo: [
                    NSLocalizedDescriptionKey: "AnaLineBridgeServer binary not found. Rebuild the app or run `cargo build --release` in Server/BridgeServer."
                ]
            )
        }

        let proc = Process()
        proc.executableURL = binary
        var args = ["--bind", bindAddress, "--port", "\(port)"]
        if !authToken.isEmpty {
            args.append(contentsOf: ["--auth-token", authToken])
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
                    if let portStr = parts.last,
                       let p = UInt16(portStr.trimmingCharacters(in: .whitespacesAndNewlines)) {
                        return p
                    }
                }
            }
            let errText = String(data: errPipe.fileHandleForReading.availableData, encoding: .utf8) ?? ""
            throw NSError(
                domain: "RadioMCHost",
                code: 500,
                userInfo: [
                    NSLocalizedDescriptionKey: errText.isEmpty ? "MC Bridge server failed to start listening." : errText
                ]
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

/// Lock-protected real-time WebSocket relay shared between the DSP render thread and MC Host UI.
private final class MCBridgeEngineRelay: @unchecked Sendable {
    private let lock = NSLock()
    private var wsTask: URLSessionWebSocketTask?
    private var heartbeatTask: Task<Void, Never>?
    private var managedTXIDs = Set<UUID>()
    private var managedRXIDs = Set<UUID>()
    private var activeWorldMeta: (worldId: String, dimension: String)?
    private var rxSeqByDevice: [UUID: UInt32] = [:]
    private var lastTelemetryAtByDevice: [UUID: UInt64] = [:]
    private var active = false

    var isStreaming: Bool {
        lock.lock()
        let v = active && wsTask != nil && (!managedRXIDs.isEmpty || !managedTXIDs.isEmpty)
        lock.unlock()
        return v
    }

    func setManagedStations(txIDs: Set<UUID>, rxIDs: Set<UUID>, world: (String, String)?) {
        lock.lock()
        managedTXIDs = txIDs
        managedRXIDs = rxIDs
        activeWorldMeta = world
        lock.unlock()
    }

    func connect(port: UInt16, authToken: String, streamBuffer: RadioSceneStreamBuffer?) {
        disconnect()
        guard let url = URL(string: "ws://127.0.0.1:\(port)/ws") else { return }
        var req = URLRequest(url: url)
        req.setValue("analine-bridge.v1", forHTTPHeaderField: "Sec-WebSocket-Protocol")
        let task = URLSession.shared.webSocketTask(with: req)
        lock.lock()
        wsTask = task
        active = true
        lock.unlock()
        task.resume()

        // Send hello with platform="analine-host" so BridgeServer forwards audio & telemetry
        var helloPayload: [String: Any] = [
            "minProtocolVersion": 1,
            "maxProtocolVersion": 1,
            "clientName": "analine-app-host",
            "platform": "analine-host",
            "modVersion": "0.1.0",
            "mcVersion": "host"
        ]
        if !authToken.isEmpty {
            helloPayload["authToken"] = authToken
        }
        let env: [String: Any] = [
            "type": "hello",
            "reqId": "host-hello",
            "ts": Int64(Date().timeIntervalSince1970 * 1000.0),
            "payload": helloPayload
        ]
        if let data = try? JSONSerialization.data(withJSONObject: env),
           let text = String(data: data, encoding: .utf8) {
            task.send(.string(text)) { _ in }
        }
        receiveNext(task: task, streamBuffer: streamBuffer)

        // Keep-alive ping every 4 seconds so BridgeServer's 15s heartbeat sweeper never evicts us
        let pingTask = Task.detached { [weak self] in
            var seq = 1
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                guard let self, let currentTask = self.activeTask(matching: task) else { break }
                let nowMs = Int64(Date().timeIntervalSince1970 * 1000.0)
                let pingEnv: [String: Any] = [
                    "type": "ping",
                    "reqId": "host-ping-\(seq)",
                    "ts": nowMs,
                    "payload": ["t0": nowMs]
                ]
                seq += 1
                if let data = try? JSONSerialization.data(withJSONObject: pingEnv),
                   let text = String(data: data, encoding: .utf8) {
                    currentTask.send(.string(text)) { _ in }
                }
            }
        }
        lock.lock()
        heartbeatTask = pingTask
        lock.unlock()
    }

    private func activeTask(matching expected: URLSessionWebSocketTask) -> URLSessionWebSocketTask? {
        lock.lock()
        defer { lock.unlock() }
        guard active, let current = wsTask, current === expected else { return nil }
        return current
    }

    func disconnect() {
        lock.lock()
        let task = wsTask
        let ping = heartbeatTask
        wsTask = nil
        heartbeatTask = nil
        active = false
        managedTXIDs.removeAll()
        managedRXIDs.removeAll()
        rxSeqByDevice.removeAll()
        lastTelemetryAtByDevice.removeAll()
        lock.unlock()
        ping?.cancel()
        task?.cancel(with: .normalClosure, reason: nil)
    }

    private func receiveNext(task: URLSessionWebSocketTask, streamBuffer: RadioSceneStreamBuffer?) {
        task.receive { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let message):
                if case .data(let raw) = message {
                    self.handleIncomingAlmp(raw, streamBuffer: streamBuffer)
                }
                self.lock.lock()
                let stillActive = self.active && self.wsTask === task
                self.lock.unlock()
                if stillActive {
                    self.receiveNext(task: task, streamBuffer: streamBuffer)
                }
            case .failure:
                break
            }
        }
    }

    private func handleIncomingAlmp(_ data: Data, streamBuffer: RadioSceneStreamBuffer?) {
        guard let streamBuffer, data.count >= 40 else { return }
        guard data[0] == 0x41, data[1] == 0x4C, data[2] == 0x4D, data[3] == 0x50,
              data[4] == 1, data[5] == 1, data[6] == 3 else {
            return
        }
        let flags = data[7]
        let uuidBytes = Array(data[8..<24])
        let uuid = NSUUID(uuidBytes: uuidBytes) as UUID
        let payloadLen = Int(data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 36, as: UInt32.self).littleEndian })
        guard payloadLen > 0, data.count == 40 + payloadLen else { return }
        let pcm = data.subdata(in: 40..<(40 + payloadLen))
        let channels = (flags & 0x01) != 0 ? 2 : 1
        let reset = (flags & 0x02) != 0
        streamBuffer.enqueuePCM16(txID: uuid, pcm16LE: pcm, channels: channels, reset: reset)
    }

    func pushRXFrame(
        rxID: UUID,
        samples: [Float],
        levelDB: Float,
        overloaded: Bool,
        spectrum: TVSpectrum?
    ) {
        lock.lock()
        guard active, let task = wsTask, managedRXIDs.contains(rxID) else {
            lock.unlock()
            return
        }
        let seq = rxSeqByDevice[rxID] ?? 0
        rxSeqByDevice[rxID] = seq &+ 1
        let nowNs = DispatchTime.now().uptimeNanoseconds
        let lastTel = lastTelemetryAtByDevice[rxID] ?? 0
        let shouldSendTelemetry = (nowNs &- lastTel) >= 100_000_000 // 10 Hz
        if shouldSendTelemetry {
            lastTelemetryAtByDevice[rxID] = nowNs
        }
        let worldMeta = activeWorldMeta
        lock.unlock()

        // 1. Send ALMP RX_DEMOD_AUDIO (frameType=2, codec=3 PCM16LE mono 48kHz)
        if !samples.isEmpty {
            var frame = Data(capacity: 40 + samples.count * 2)
            frame.append(contentsOf: [0x41, 0x4C, 0x4D, 0x50, 1, 2, 3, 0])
            var u = rxID.uuid
            withUnsafeBytes(of: &u) { frame.append(contentsOf: $0) }
            var seqLE = seq.littleEndian
            withUnsafeBytes(of: &seqLE) { frame.append(contentsOf: $0) }
            var sampleLE = Int64(Date().timeIntervalSince1970 * 48_000.0).littleEndian
            withUnsafeBytes(of: &sampleLE) { frame.append(contentsOf: $0) }
            var lenLE = UInt32(samples.count * 2).littleEndian
            withUnsafeBytes(of: &lenLE) { frame.append(contentsOf: $0) }
            for s in samples {
                let clamped = max(-1.0, min(1.0, s.isFinite ? s : 0.0))
                var i16 = Int16(clamped * 32767.0).littleEndian
                withUnsafeBytes(of: &i16) { frame.append(contentsOf: $0) }
            }
            task.send(.data(frame)) { _ in }
        }

        // 2. Throttled S-meter + SNR + 64-bin waterfall telemetry
        if shouldSendTelemetry {
            let (rssiDbm, snrDb, wfBins) = computeTelemetry(levelDB: levelDB, spectrum: spectrum)
            let sUnits = max(0.0, min(15.0, (rssiDbm + 127.0) / 6.0))
            let sText: String
            if rssiDbm >= -73.0 {
                let over = Int(((rssiDbm + 73.0) / 10.0).rounded()) * 10
                sText = over > 0 ? "S9+\(over)" : "S9"
            } else {
                let sInt = max(0, min(9, Int(sUnits.rounded())))
                sText = "S\(sInt)"
            }
            var payload: [String: Any] = [
                "deviceId": rxID.uuidString.lowercased(),
                "dimension": worldMeta?.dimension ?? "minecraft:overworld",
                "rssiDbm": rssiDbm,
                "snrDb": snrDb,
                "sUnits": sUnits,
                "sText": sText,
                "overloaded": overloaded,
                "waterfall": wfBins
            ]
            if let wid = worldMeta?.worldId {
                payload["worldId"] = wid
            }
            let env: [String: Any] = [
                "type": "device_telemetry",
                "ts": Int64(Date().timeIntervalSince1970 * 1000.0),
                "payload": payload
            ]
            if let data = try? JSONSerialization.data(withJSONObject: env),
               let text = String(data: data, encoding: .utf8) {
                task.send(.string(text)) { _ in }
            }
        }
    }

    func pushTXFrame(
        txID: UUID,
        spectrum: TVSpectrum?,
        powerDBm: Float
    ) {
        lock.lock()
        guard active, let task = wsTask, managedTXIDs.contains(txID) else {
            lock.unlock()
            return
        }
        let nowNs = DispatchTime.now().uptimeNanoseconds
        let lastTel = lastTelemetryAtByDevice[txID] ?? 0
        guard (nowNs &- lastTel) >= 100_000_000 else { // 10 Hz
            lock.unlock()
            return
        }
        lastTelemetryAtByDevice[txID] = nowNs
        let worldMeta = activeWorldMeta
        lock.unlock()

        let (_, snrDb, wfBins) = computeTelemetry(levelDB: 0.0, spectrum: spectrum)
        let sText = String(format: "TX %.0fdBm", powerDBm)
        var payload: [String: Any] = [
            "deviceId": txID.uuidString.lowercased(),
            "dimension": worldMeta?.dimension ?? "minecraft:overworld",
            "rssiDbm": Double(powerDBm),
            "snrDb": snrDb,
            "sUnits": min(15.0, max(0.0, Double(powerDBm) / 5.0)),
            "sText": sText,
            "overloaded": false,
            "waterfall": wfBins
        ]
        if let wid = worldMeta?.worldId {
            payload["worldId"] = wid
        }
        let env: [String: Any] = [
            "type": "device_telemetry",
            "ts": Int64(Date().timeIntervalSince1970 * 1000.0),
            "payload": payload
        ]
        if let data = try? JSONSerialization.data(withJSONObject: env),
           let text = String(data: data, encoding: .utf8) {
            task.send(.string(text)) { _ in }
        }
    }

    private func computeTelemetry(levelDB: Float, spectrum: TVSpectrum?) -> (Double, Double, [Int]) {
        let binCount = 64
        guard let power = spectrum?.powerDB, !power.isEmpty else {
            let rssi = Double(max(-127.0, min(-10.0, levelDB - 40.0)))
            return (rssi, max(0.0, rssi + 115.0), [Int](repeating: 0, count: binCount))
        }
        var bins = [Int](repeating: 0, count: binCount)
        var peak: Float = -150.0
        var sortedSample: [Float] = []
        sortedSample.reserveCapacity(binCount)
        for i in 0..<binCount {
            let start = (i * power.count) / binCount
            let end = max(start + 1, ((i + 1) * power.count) / binCount)
            var m: Float = -150.0
            for j in start..<min(end, power.count) {
                let v = power[j]
                if v.isFinite && v > m { m = v }
            }
            if m > peak { peak = m }
            sortedSample.append(m)
            let norm = (m + 130.0) / 110.0
            bins[i] = max(0, min(255, Int((norm * 255.0).rounded())))
        }
        sortedSample.sort()
        let floor = sortedSample[sortedSample.count / 3]
        let snr = Double(max(0.0, peak - floor))
        return (Double(peak), snr, bins)
    }
}

@MainActor
final class RadioMCHostManager: ObservableObject {
    static let defaultPort: UInt16 = 19841

    @Published private(set) var running = false
    @Published private(set) var starting = false
    @Published private(set) var boundPort: UInt16 = 0
    @Published private(set) var endpointDisplay = ""
    @Published private(set) var lanAddresses: [String] = []
    @Published private(set) var sessions = 0
    @Published private(set) var activeWorld: MCBridgeWorldState?
    @Published private(set) var devices: [MCBridgeDeviceState] = []
    @Published private(set) var errorMessage: String?

    private weak var sceneModel: RadioSceneModel?
    private let hostProcess = RadioMCHostProcess()
    private let relay = MCBridgeEngineRelay()
    private var pollTask: Task<Void, Never>?
    private var managedTXIDs = Set<UUID>()
    private var managedRXIDs = Set<UUID>()
    private var savedLocalSettings: RadioSceneSettings?
    private var lastSyncedSignature = ""

    nonisolated var isEngineStreaming: Bool {
        relay.isStreaming
    }

    nonisolated func pushRXFrame(
        rxID: UUID,
        samples: [Float],
        levelDB: Float,
        overloaded: Bool,
        spectrum: TVSpectrum?
    ) {
        relay.pushRXFrame(
            rxID: rxID,
            samples: samples,
            levelDB: levelDB,
            overloaded: overloaded,
            spectrum: spectrum
        )
    }

    nonisolated func pushTXFrame(
        txID: UUID,
        spectrum: TVSpectrum?,
        powerDBm: Float
    ) {
        relay.pushTXFrame(txID: txID, spectrum: spectrum, powerDBm: powerDBm)
    }

    nonisolated(unsafe) private var terminationObserver: NSObjectProtocol?

    init() {
        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.stopHost()
            }
        }
    }

    deinit {
        if let obs = terminationObserver {
            NotificationCenter.default.removeObserver(obs)
        }
        pollTask?.cancel()
        relay.disconnect()
        hostProcess.stop()
    }

    func attach(to model: RadioSceneModel) {
        self.sceneModel = model
    }

    func startHost(port: UInt16 = RadioMCHostManager.defaultPort, allowLAN: Bool = false, authToken: String = "") {
        guard !running && !starting else { return }
        starting = true
        errorMessage = nil
        let bind = allowLAN ? "0.0.0.0" : "127.0.0.1"
        let trimmedToken = authToken.trimmingCharacters(in: .whitespacesAndNewlines)

        Task {
            do {
                let actualPort = try await hostProcess.start(bindAddress: bind, port: port, authToken: trimmedToken)
                self.boundPort = actualPort
                self.running = true
                self.starting = false
                self.endpointDisplay = "ws://127.0.0.1:\(actualPort)/ws"
                self.lanAddresses = allowLAN
                    ? radioMultiplayerLocalIPv4Addresses().map { "ws://\($0):\(actualPort)/ws" }
                    : []
                self.relay.connect(
                    port: actualPort,
                    authToken: trimmedToken,
                    streamBuffer: self.sceneModel?.multiplayerStreamBuffer
                )
                self.startPolling(port: actualPort)
            } catch {
                self.starting = false
                self.running = false
                self.errorMessage = error.localizedDescription
            }
        }
    }

    func stopHost() {
        pollTask?.cancel()
        pollTask = nil
        relay.disconnect()
        clearManagedSceneStations()
        hostProcess.stop()
        running = false
        starting = false
        boundPort = 0
        endpointDisplay = ""
        lanAddresses = []
        sessions = 0
        activeWorld = nil
        devices = []
        lastSyncedSignature = ""
        errorMessage = nil
    }

    private func startPolling(port: UInt16) {
        pollTask?.cancel()
        guard let url = URL(string: "http://127.0.0.1:\(port)/api/v1/state") else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    var req = URLRequest(url: url)
                    req.timeoutInterval = 1.5
                    let (data, _) = try await URLSession.shared.data(for: req)
                    let snap = try JSONDecoder().decode(MCBridgeServerSnapshot.self, from: data)
                    await MainActor.run {
                        guard let self, self.running else { return }
                        // Exclude the app's own internal analine-host engine session from displayed MC session count
                        self.sessions = max(0, snap.sessions - 1)
                        self.activeWorld = snap.world ?? snap.worlds.first
                        let sorted = snap.devices.sorted { $0.deviceId < $1.deviceId }
                        self.devices = sorted
                        // The inventory spans dimensions, but one RF scene has one coordinate system.
                        let world = self.activeWorld
                        let visible = sorted.filter { $0.worldId == world?.worldId && $0.dimension == world?.dimension }
                        self.syncDevicesToRadioScene(visible, world: world)
                    }
                } catch {
                    // Ignore transient poll errors while starting or shutting down
                }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
    }

    private func syncDevicesToRadioScene(_ devices: [MCBridgeDeviceState], world: MCBridgeWorldState?) {
        guard let model = sceneModel, model.environmentMode == .mcHost else { return }
        let sig = (world?.id ?? "") + "|" + devices.map { "\($0.deviceId):\($0.revision)" }.joined(separator: ",")
        if sig == lastSyncedSignature {
            return
        }
        lastSyncedSignature = sig

        let seaLevel = world?.seaLevel ?? 63
        if savedLocalSettings == nil {
            savedLocalSettings = model.settings
        }
        var next = model.settings
        next.transmitters.removeAll()
        next.receivers.removeAll()

        var newTXIDs = Set<UUID>()
        var newRXIDs = Set<UUID>()

        for dev in devices {
            guard let id = dev.uuid else { continue }
            let posXKm = max(-10.0, min(10.0, Double(dev.pos.x) / 1000.0))
            let posYKm = max(-10.0, min(10.0, Double(dev.pos.z) / 1000.0))
            let heightM = max(2.0, min(300.0, Double(dev.pos.y - seaLevel) + 2.0))
            let mode = RadioSceneMode(rawValue: dev.modeName) ?? .fm
            var ant = RadioAntennaSettings(type: RadioAntennaType(rawValue: dev.antennaTypeName) ?? .isotropic)
            ant.azimuthDegrees = max(0.0, min(360.0, dev.azimuthDeg))
            ant.elevationDegrees = max(-90.0, min(90.0, dev.elevationDeg))
            if let g = dev.antennaGainDbi {
                ant.peakGainDBi = max(-30.0, min(50.0, g))
            }

            if dev.kind == "creative_tx" {
                guard next.transmitters.count < RadioSceneSettings.transmitterSlots else { continue }
                var tx = RadioSceneTX(id: id)
                tx.enabled = dev.powered && dev.ptt
                tx.mode = mode
                tx.carrierHz = max(RadioSceneSettings.minFrequencyHz, min(RadioSceneSettings.maxFrequencyHz, dev.frequencyHz))
                tx.powerDBm = max(RadioSceneTX.powerRangeDBm.lowerBound, min(RadioSceneTX.powerRangeDBm.upperBound, dev.powerDbm))
                tx.positionKm = posXKm
                tx.positionYKm = posYKm
                tx.heightM = heightM
                tx.antenna = ant
                next.transmitters.append(tx)
                newTXIDs.insert(id)
            } else if dev.kind == "creative_rx" {
                guard next.receivers.count < RadioSceneSettings.receiverSlots else { continue }
                var rx = RadioSceneRX(id: id)
                rx.enabled = dev.powered
                rx.mode = mode
                rx.tuningHz = max(RadioSceneSettings.minFrequencyHz, min(RadioSceneSettings.maxFrequencyHz, dev.frequencyHz))
                rx.gainDB = max(RadioRFCalibration.rxGainRangeDB.lowerBound, min(RadioRFCalibration.rxGainRangeDB.upperBound, dev.gainDb))
                rx.positionKm = posXKm
                rx.positionYKm = posYKm
                rx.heightM = min(150.0, heightM)
                rx.antenna = ant
                next.receivers.append(rx)
                newRXIDs.insert(id)
            }
        }

        if next.receivers.isEmpty, let fallbackRX = savedLocalSettings?.receivers.first {
            next.receivers.append(fallbackRX)
        }
        if !newTXIDs.isEmpty || !newRXIDs.isEmpty {
            next.propagation.dimension = .twoD
        }

        managedTXIDs = newTXIDs
        managedRXIDs = newRXIDs
        relay.setManagedStations(txIDs: newTXIDs, rxIDs: newRXIDs, world: world.map { ($0.worldId, $0.dimension) })
        model.applyMultiplayerScene(next)

        if (!newTXIDs.isEmpty || !newRXIDs.isEmpty) && !model.clock.playing {
            model.play()
        }
    }

    private func clearManagedSceneStations() {
        managedTXIDs.removeAll()
        managedRXIDs.removeAll()
        guard let model = sceneModel else {
            savedLocalSettings = nil
            return
        }
        model.multiplayerStreamBuffer.clearAll()
        if let restored = savedLocalSettings {
            savedLocalSettings = nil
            model.applyMultiplayerScene(restored)
        }
    }
}
