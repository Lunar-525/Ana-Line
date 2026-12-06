import Foundation
import SwiftUI

enum RadioProxyMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case system
    case custom
    case direct

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: L("System Proxy")
        case .custom: L("Custom Proxy")
        case .direct: L("Direct (No Proxy)")
        }
    }
}

enum RadioProxyScheme: String, Codable, Equatable, Sendable {
    case http
    case https
    case socks5

    var displayName: String {
        switch self {
        case .http: "HTTP"
        case .https: "HTTPS"
        case .socks5: "SOCKS5"
        }
    }
}

struct RadioProxyEndpoint: Equatable, Sendable {
    let scheme: RadioProxyScheme
    let host: String
    let port: Int
    let username: String?
    let password: String?

    var summary: String {
        "\(scheme.displayName) · \(host):\(port)"
    }

    static func parse(_ raw: String) -> RadioProxyEndpoint? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let normalized = trimmed.contains("://") ? trimmed : "http://\(trimmed)"
        guard let components = URLComponents(string: normalized),
              let rawScheme = components.scheme?.lowercased(),
              let host = components.host, !host.isEmpty,
              let port = components.port, (1...65535).contains(port) else {
            return nil
        }
        let scheme: RadioProxyScheme
        switch rawScheme {
        case "http": scheme = .http
        case "https": scheme = .https
        case "socks", "socks5", "socks5h": scheme = .socks5
        default: return nil
        }
        return RadioProxyEndpoint(
            scheme: scheme,
            host: host,
            port: port,
            username: components.user,
            password: components.password
        )
    }
}

struct RadioNetworkConfigSnapshot: Equatable, Sendable {
    let proxyMode: RadioProxyMode
    let customProxy: RadioProxyEndpoint?
    let kiwiDirectoryURL: URL

    var activeProxyDescription: String {
        switch proxyMode {
        case .system: return L("System Proxy")
        case .direct: return L("Direct")
        case .custom:
            if let customProxy { return customProxy.summary }
            return L("Invalid Proxy")
        }
    }

    /// Builds a `URLSessionConfiguration` honoring the configured proxy mode for
    /// both HTTP(S) directory requests and WebSocket (`ws://` / `wss://`) IQ streams.
    func makeURLSessionConfiguration(timeout: TimeInterval = 15) -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = 300
        config.waitsForConnectivity = false
        switch proxyMode {
        case .system:
            break
        case .direct:
            config.connectionProxyDictionary = [:]
        case .custom:
            if let proxy = customProxy {
                var dict: [AnyHashable: Any] = [:]
                switch proxy.scheme {
                case .http, .https:
                    dict["HTTPEnable"] = 1
                    dict["HTTPProxy"] = proxy.host
                    dict["HTTPPort"] = proxy.port
                    dict["HTTPSEnable"] = 1
                    dict["HTTPSProxy"] = proxy.host
                    dict["HTTPSPort"] = proxy.port
                    if let user = proxy.username, !user.isEmpty {
                        dict["HTTPUser"] = user
                        dict["HTTPSUser"] = user
                    }
                    if let pass = proxy.password {
                        dict["HTTPPassword"] = pass
                        dict["HTTPSPassword"] = pass
                    }
                case .socks5:
                    dict["SOCKSEnable"] = 1
                    dict["SOCKSProxy"] = proxy.host
                    dict["SOCKSPort"] = proxy.port
                    if let user = proxy.username, !user.isEmpty {
                        dict["SOCKSUser"] = user
                    }
                    if let pass = proxy.password {
                        dict["SOCKSPassword"] = pass
                    }
                }
                config.connectionProxyDictionary = dict
            }
        }
        return config
    }
}

@MainActor
final class RadioNetworkPreferences: ObservableObject {
    static let shared = RadioNetworkPreferences()
    static let defaultKiwiDirectoryURLString = "https://cdn.aethersdr.com/kiwi.json"

    private let defaults: UserDefaults

    @Published var proxyMode: RadioProxyMode {
        didSet { defaults.set(proxyMode.rawValue, forKey: "radioProxyMode") }
    }
    @Published var proxyAddress: String {
        didSet { defaults.set(proxyAddress, forKey: "radioProxyAddress") }
    }
    @Published var kiwiDirectoryURLString: String {
        didSet { defaults.set(kiwiDirectoryURLString, forKey: "radioKiwiDirectoryURL") }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let rawMode = defaults.string(forKey: "radioProxyMode") ?? RadioProxyMode.system.rawValue
        proxyMode = RadioProxyMode(rawValue: rawMode) ?? .system
        proxyAddress = defaults.string(forKey: "radioProxyAddress") ?? "http://127.0.0.1:7890"
        let savedDir = defaults.string(forKey: "radioKiwiDirectoryURL")?.trimmingCharacters(in: .whitespacesAndNewlines)
        kiwiDirectoryURLString = (savedDir?.isEmpty == false ? savedDir! : Self.defaultKiwiDirectoryURLString)
    }

    var parsedCustomProxy: RadioProxyEndpoint? {
        RadioProxyEndpoint.parse(proxyAddress)
    }

    var kiwiDirectoryURL: URL {
        URL(string: kiwiDirectoryURLString.trimmingCharacters(in: .whitespacesAndNewlines))
            ?? URL(string: Self.defaultKiwiDirectoryURLString)!
    }

    var snapshot: RadioNetworkConfigSnapshot {
        RadioNetworkConfigSnapshot(
            proxyMode: proxyMode,
            customProxy: parsedCustomProxy,
            kiwiDirectoryURL: kiwiDirectoryURL
        )
    }
}

struct RadioNetworkPreferencesView: View {
    @ObservedObject var preferences: RadioNetworkPreferences
    @State private var testing = false
    @State private var testStatus: String?
    @State private var testSucceeded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Radio WebSDR & Proxy")).font(.headline)

            HStack {
                Text(L("Proxy mode"))
                Spacer()
                Picker("", selection: $preferences.proxyMode) {
                    ForEach(RadioProxyMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .labelsHidden()
                .frame(width: 190)
            }

            if preferences.proxyMode == .custom {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(L("Proxy address"))
                        Spacer()
                        TextField("http://127.0.0.1:7890 / socks5://127.0.0.1:1080", text: $preferences.proxyAddress)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11, design: .monospaced))
                            .frame(width: 270)
                    }
                    if let parsed = preferences.parsedCustomProxy {
                        Text(String(format: L("Active proxy: %@ (used for WebSocket, TCP & directory)"), parsed.summary))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text(L("Enter a valid proxy URL with port, e.g. http://127.0.0.1:7890 or socks5://127.0.0.1:1080"))
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
            }

            HStack {
                Text(L("KiwiSDR directory"))
                Spacer()
                TextField(RadioNetworkPreferences.defaultKiwiDirectoryURLString, text: $preferences.kiwiDirectoryURLString)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11, design: .monospaced))
                    .frame(width: 240)
                Button {
                    preferences.kiwiDirectoryURLString = RadioNetworkPreferences.defaultKiwiDirectoryURLString
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                }
                .buttonStyle(.borderless)
                .help(L("Restore default directory URL"))
            }

            HStack(spacing: 8) {
                Button(testing ? L("Testing…") : L("Test Proxy & Directory")) {
                    runTest()
                }
                .disabled(testing || (preferences.proxyMode == .custom && preferences.parsedCustomProxy == nil))

                if let testStatus {
                    Text(testStatus)
                        .font(.caption)
                        .foregroundStyle(testSucceeded ? Color.green : Color.orange)
                        .lineLimit(2)
                }
            }

            Text(L("Applies to online KiwiSDR / Web-888 / PhantomSDR-Plus / SpyServer / RTL-TCP IQ streaming and public directory fetching."))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func runTest() {
        testing = true
        testStatus = nil
        let snap = preferences.snapshot
        Task {
            let start = ContinuousClock.now
            do {
                let session = URLSession(configuration: snap.makeURLSessionConfiguration(timeout: 10))
                defer { session.invalidateAndCancel() }
                var req = URLRequest(url: snap.kiwiDirectoryURL)
                req.httpMethod = "HEAD"
                let (_, response) = try await session.data(for: req)
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                let d = start.duration(to: .now).components
                let ms = Int((Double(d.seconds) + Double(d.attoseconds) / 1e18) * 1000)
                if (200...399).contains(code) {
                    testSucceeded = true
                    testStatus = String(format: L("OK (HTTP %d · %d ms)"), code, ms)
                } else {
                    testSucceeded = false
                    testStatus = String(format: L("HTTP %d"), code)
                }
            } catch {
                testSucceeded = false
                testStatus = error.localizedDescription
            }
            testing = false
        }
    }
}
