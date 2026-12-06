import Foundation

enum RadioWebSDRPlatform: String, CaseIterable, Codable, Sendable, Identifiable {
    case kiwiSDR = "KiwiSDR"
    case web888 = "Web-888"
    case phantomSDRPlus = "PhantomSDR-Plus"
    case spyServer = "SpyServer"
    case rtlTCP = "RTL-TCP"

    var id: String { rawValue }

    var shortBadge: String {
        switch self {
        case .kiwiSDR: "KIWI"
        case .web888: "W888"
        case .phantomSDRPlus: "PHAN"
        case .spyServer: "SPY"
        case .rtlTCP: "RTL"
        }
    }

    var defaultPort: Int {
        switch self {
        case .kiwiSDR, .web888: 8073
        case .phantomSDRPlus: 8073
        case .spyServer: 5555
        case .rtlTCP: 1234
        }
    }

    var transportLabel: String {
        switch self {
        case .kiwiSDR, .web888, .phantomSDRPlus: "WebSocket"
        case .spyServer, .rtlTCP: "TCP"
        }
    }

    var supportsWebSocket: Bool {
        switch self {
        case .kiwiSDR, .web888, .phantomSDRPlus: true
        case .spyServer, .rtlTCP: false
        }
    }

    var placeholderHost: String {
        switch self {
        case .kiwiSDR: "kiwi.example.com:8073"
        case .web888: "web888.example.com:8073"
        case .phantomSDRPlus: "phantom.example.com:8073"
        case .spyServer: "sdr://spy.example.com:5555"
        case .rtlTCP: "127.0.0.1:1234"
        }
    }

    var bandwidthHint: String {
        switch self {
        case .kiwiSDR: "12 / 20.25 kS/s · HF 0–30 MHz"
        case .web888: "12 / 20.25 kS/s · HF/VHF"
        case .phantomSDRPlus: "12 / 24 / 48 kHz · Kiwi-compat IQ"
        case .spyServer: "48 kHz – MHz · HF/VHF/UHF/WFM"
        case .rtlTCP: "250 kS/s · VHF/UHF"
        }
    }

    var directoryURL: URL? {
        switch self {
        case .kiwiSDR, .web888: URL(string: "http://rx.linkfanel.net/")
        case .phantomSDRPlus: URL(string: "https://phantomsdr.github.io/servers")
        case .spyServer: URL(string: "https://airspy.com/directory/")
        case .rtlTCP: nil
        }
    }
}

struct RadioWebSDRServer: Identifiable, Codable, Equatable, Sendable {
    var id: String
    var platform: RadioWebSDRPlatform
    var name: String
    var host: String
    var port: Int
    var useTLS: Bool
    var path: String
    var location: String
    var antenna: String
    var bands: String
    var users: Int
    var usersMax: Int
    var snr: Double?
    var offline: Bool
    var allowsThirdPartyAPI: Bool
    var password: String

    init(
        id: String? = nil,
        platform: RadioWebSDRPlatform,
        name: String,
        host: String,
        port: Int? = nil,
        useTLS: Bool = false,
        path: String = "",
        location: String = "",
        antenna: String = "",
        bands: String = "",
        users: Int = 0,
        usersMax: Int = 4,
        snr: Double? = nil,
        offline: Bool = false,
        allowsThirdPartyAPI: Bool = true,
        password: String = ""
    ) {
        let resolvedPort = port ?? platform.defaultPort
        self.id = id ?? "\(platform.rawValue):\(host.lowercased()):\(resolvedPort)"
        self.platform = platform
        self.name = name.isEmpty ? "\(host):\(resolvedPort)" : name
        self.host = host
        self.port = resolvedPort
        self.useTLS = useTLS
        self.path = path
        self.location = location
        self.antenna = antenna
        self.bands = bands
        self.users = users
        self.usersMax = usersMax
        self.snr = snr
        self.offline = offline
        self.allowsThirdPartyAPI = allowsThirdPartyAPI
        self.password = password
    }

    var hasFreeSlot: Bool {
        !offline && (usersMax <= 0 || users < usersMax)
    }

    var endpointSummary: String {
        "\(host):\(port)"
    }
}

/// Parses KiwiSDR JSON directory feeds (`https://cdn.aethersdr.com/kiwi.json`)
/// with defensive handling for numeric/string variations and third-party API
/// access policies.
enum RadioWebSDRDirectoryParser {
    static func parseKiwiJSON(_ data: Data) throws -> [RadioWebSDRServer] {
        let root = try JSONSerialization.jsonObject(with: data, options: [])
        let records: [[String: Any]]
        if let array = root as? [[String: Any]] {
            records = array
        } else if let dict = root as? [String: Any] {
            if let list = dict["stations"] as? [[String: Any]] { records = list }
            else if let list = dict["servers"] as? [[String: Any]] { records = list }
            else if let list = dict["receivers"] as? [[String: Any]] { records = list }
            else if let list = dict["kiwis"] as? [[String: Any]] { records = list }
            else { records = [] }
        } else {
            records = []
        }

        var result: [RadioWebSDRServer] = []
        result.reserveCapacity(records.count)
        var seen = Set<String>()

        for item in records {
            guard let endpoint = extractEndpoint(from: item) else { continue }
            let offline = parseBool(item["offline"]) ?? false
            let status = (item["status"] as? String)?.lowercased() ?? ""
            let isOffline = offline || status == "offline" || status == "down"

            let users = parseInt(item["users"]) ?? 0
            let usersMax = parseInt(item["users_max"] ?? item["usersMax"]) ?? 4
            let allowsAPI = evaluateThirdPartyAPIPolicy(item)

            let rawName = (item["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let location = (item["loc"] as? String ?? item["location"] as? String ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let antenna = (item["ant"] as? String ?? item["antenna"] as? String ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let bands = parseBands(item["bands"])
            let snr = parseSNR(item["snr"])
            let hw = (item["sdr_hw"] as? String ?? "").lowercased()
            let platform: RadioWebSDRPlatform = hw.contains("web-888") || hw.contains("web888") ? .web888 : .kiwiSDR

            let server = RadioWebSDRServer(
                platform: platform,
                name: rawName.isEmpty ? "\(endpoint.host):\(endpoint.port)" : rawName,
                host: endpoint.host,
                port: endpoint.port,
                useTLS: endpoint.useTLS,
                path: endpoint.path,
                location: location,
                antenna: antenna,
                bands: bands,
                users: users,
                usersMax: usersMax,
                snr: snr,
                offline: isOffline,
                allowsThirdPartyAPI: allowsAPI
            )
            if seen.insert(server.id).inserted {
                result.append(server)
            }
        }

        return result.sorted { a, b in
            if a.hasFreeSlot != b.hasFreeSlot { return a.hasFreeSlot }
            if a.allowsThirdPartyAPI != b.allowsThirdPartyAPI { return a.allowsThirdPartyAPI }
            let sa = a.snr ?? -1, sb = b.snr ?? -1
            if abs(sa - sb) > 0.01 { return sa > sb }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }

    static func parseManualEndpoint(_ rawInput: String, defaultPort: Int) -> (host: String, port: Int, useTLS: Bool, path: String)? {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let hasScheme = trimmed.contains("://")
        let normalized = hasScheme ? trimmed : "http://\(trimmed)"
        guard let comps = URLComponents(string: normalized),
              let host = comps.host, !host.isEmpty else {
            return nil
        }
        let scheme = comps.scheme?.lowercased() ?? "http"
        let useTLS = scheme == "https" || scheme == "wss"
        let port = comps.port ?? (hasScheme && useTLS ? 443 : defaultPort)
        guard (1...65535).contains(port) else { return nil }
        let path = comps.path == "/" ? "" : comps.path
        return (host, port, useTLS, path)
    }

    private static func extractEndpoint(from item: [String: Any]) -> (host: String, port: Int, useTLS: Bool, path: String)? {
        if let urlStr = item["url"] as? String,
           let parsed = parseManualEndpoint(urlStr, defaultPort: 8073) {
            return parsed
        }
        if let host = (item["host"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !host.isEmpty {
            let port = parseInt(item["port"]) ?? 8073
            let useTLS = parseBool(item["tls"] ?? item["https"]) ?? false
            return (host, port, useTLS, "")
        }
        return nil
    }

    private static func evaluateThirdPartyAPIPolicy(_ item: [String: Any]) -> Bool {
        if let allowed = parseBool(item["api_allowed"] ?? item["allow_api"] ?? item["allows_api"]) {
            if !allowed { return false }
        }
        if let blocked = parseBool(item["api_blocked"] ?? item["no_api"] ?? item["password_required"] ?? item["auth_required"]) {
            if blocked { return false }
        }
        if let policy = (item["api_policy"] as? String ?? item["api"] as? String ?? item["access"] as? String)?.lowercased() {
            if policy.contains("deny") || policy.contains("block") || policy.contains("disallowed") ||
               policy.contains("forbid") || policy.contains("none") || policy.contains("private") || policy == "no" {
                return false
            }
        }
        if let extAPI = parseInt(item["ext_api"]), extAPI < 0 {
            return false
        }
        if let usersMax = parseInt(item["users_max"] ?? item["usersMax"]), usersMax <= 0 {
            return false
        }
        return true
    }

    private static func parseInt(_ raw: Any?) -> Int? {
        if let n = raw as? Int { return n }
        if let n = raw as? Double { return Int(n) }
        if let s = raw as? String { return Int(s.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }

    private static func parseBool(_ raw: Any?) -> Bool? {
        if let b = raw as? Bool { return b }
        if let n = raw as? Int { return n != 0 }
        if let s = raw as? String {
            switch s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "1", "true", "yes", "on": return true
            case "0", "false", "no", "off": return false
            default: return nil
            }
        }
        return nil
    }

    private static func parseSNR(_ raw: Any?) -> Double? {
        if let d = raw as? Double { return d }
        if let i = raw as? Int { return Double(i) }
        if let s = raw as? String {
            let first = s.split(separator: ",").first.map(String.init) ?? s
            return Double(first.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return nil
    }

    private static func parseBands(_ raw: Any?) -> String {
        if let s = raw as? String { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let arr = raw as? [String] { return arr.joined(separator: ", ") }
        if let arr = raw as? [Any] {
            return arr.compactMap { "\($0)" }.joined(separator: "-")
        }
        return ""
    }
}

@MainActor
final class RadioWebSDRDirectoryStore: ObservableObject {
    static let shared = RadioWebSDRDirectoryStore()
    private static let recentsKey = "radioWebSDRRecentServers"

    @Published var servers: [RadioWebSDRServer] = []
    @Published var loading = false
    @Published var errorMessage: String?
    @Published var lastUpdated: Date?
    @Published var recentServers: [RadioWebSDRServer] = []

    init() {
        loadRecents()
    }

    func refreshIfStale() {
        if let lastUpdated, Date().timeIntervalSince(lastUpdated) < 600, !servers.isEmpty {
            return
        }
        refresh()
    }

    func refresh() {
        guard !loading else { return }
        loading = true
        errorMessage = nil
        let net = RadioNetworkPreferences.shared.snapshot
        Task {
            do {
                let session = URLSession(configuration: net.makeURLSessionConfiguration(timeout: 15))
                defer { session.invalidateAndCancel() }
                let (data, response) = try await session.data(from: net.kiwiDirectoryURL)
                if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                    throw URLError(.badServerResponse)
                }
                let parsed = try await Task.detached {
                    try RadioWebSDRDirectoryParser.parseKiwiJSON(data)
                }.value
                servers = parsed
                lastUpdated = Date()
            } catch {
                errorMessage = error.localizedDescription
            }
            loading = false
        }
    }

    func recordRecent(_ server: RadioWebSDRServer) {
        recentServers.removeAll { $0.id == server.id }
        recentServers.insert(server, at: 0)
        if recentServers.count > 12 {
            recentServers = Array(recentServers.prefix(12))
        }
        if let data = try? JSONEncoder().encode(recentServers) {
            UserDefaults.standard.set(data, forKey: Self.recentsKey)
        }
    }

    private func loadRecents() {
        guard let data = UserDefaults.standard.data(forKey: Self.recentsKey),
              let decoded = try? JSONDecoder().decode([RadioWebSDRServer].self, from: data) else { return }
        recentServers = decoded
    }
}
