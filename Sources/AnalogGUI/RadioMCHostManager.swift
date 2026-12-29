import Foundation
import AppKit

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

struct MCBridgeDeviceState: Codable, Identifiable, Equatable {
    let deviceId: String
    let worldId: String
    let dimension: String
    let kind: String
    let pos: MCBridgeDevicePos
    let revision: Int

    var id: String { deviceId }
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

    private let hostProcess = RadioMCHostProcess()
    private var pollTask: Task<Void, Never>?

    deinit {
        pollTask?.cancel()
        hostProcess.stop()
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
        hostProcess.stop()
        running = false
        starting = false
        boundPort = 0
        endpointDisplay = ""
        lanAddresses = []
        sessions = 0
        activeWorld = nil
        devices = []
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
                        self.sessions = snap.sessions
                        self.activeWorld = snap.world ?? snap.worlds.first
                        self.devices = snap.devices.sorted { $0.deviceId < $1.deviceId }
                    }
                } catch {
                    // Ignore transient poll errors while starting or shutting down
                }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }
}
