import SwiftUI
import Darwin

// Keep the library mapped until process exit, including during Rust thread teardown.
@MainActor
private final class BridgeHost: ObservableObject {
    static let shared = BridgeHost()
    typealias Start = @convention(c) (UInt16) -> UInt16
    typealias Stop = @convention(c) () -> Void
    typealias Count = @convention(c) () -> UInt
    private var handle: UnsafeMutableRawPointer?
    private var stopServer: Stop?
    private var count: Count?
    private var poll: Task<Void, Never>?
    @Published var running = false
    @Published var status = "Stopped"

    func start() {
        guard !running else { return }
        if handle == nil, let dir = Bundle.main.privateFrameworksURL {
            handle = dlopen(dir.appendingPathComponent("libanaline_bridge.dylib").path, RTLD_NOW | RTLD_LOCAL)
        }
        guard let handle,
              let startFn = dlsym(handle, "analine_bridge_start"),
              let stopFn = dlsym(handle, "analine_bridge_stop"),
              let countFn = dlsym(handle, "analine_bridge_worlds") else {
            status = "Bridge unavailable · build with ./build.sh"
            return
        }
        guard unsafeBitCast(startFn, to: Start.self)(19841) != 0 else {
            status = "Cannot bind 127.0.0.1:19841"
            return
        }
        stopServer = unsafeBitCast(stopFn, to: Stop.self)
        count = unsafeBitCast(countFn, to: Count.self)
        running = true
        status = "127.0.0.1:19841"
        poll = Task { [weak self] in
            while !Task.isCancelled {
                let worlds = self?.count?() ?? 0
                self?.status = "127.0.0.1:19841 · Worlds \(worlds)"
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    func stop() {
        poll?.cancel()
        stopServer?()
        running = false
        status = "Stopped"
    }
}

@MainActor
struct BridgeCommands: Commands {
    @ObservedObject private var host = BridgeHost.shared
    var body: some Commands {
        CommandMenu("ANA-LINE Bridge") {
            Text(host.status)
            Button(host.running ? "Stop Server" : "Start Server") {
                if host.running { host.stop() } else { host.start() }
            }
        }
    }
}
