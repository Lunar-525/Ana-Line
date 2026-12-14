import Foundation
import AnalogCore

struct RadioSessionDocument: Codable, Equatable {
    static let expectedFormat = "AnaLine Radio Session"
    static let currentVersion = 2

    var format = Self.expectedFormat
    var version = Self.currentVersion
    var settings: RadioSceneSettings
    var soloedTX: [UUID]
    var monitor: RadioSceneMonitor
    var muted: Bool
    var volume: Float
    var environmentRX: UUID?
    var sources: [TXSourceReference]

    init(
        format: String = Self.expectedFormat,
        version: Int = Self.currentVersion,
        settings: RadioSceneSettings,
        soloedTX: [UUID],
        monitor: RadioSceneMonitor,
        muted: Bool,
        volume: Float,
        environmentRX: UUID?,
        sources: [TXSourceReference]
    ) {
        self.format = format
        self.version = version
        self.settings = settings
        self.soloedTX = soloedTX
        self.monitor = monitor
        self.muted = muted
        self.volume = volume
        self.environmentRX = environmentRX
        self.sources = sources
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        format = try c.decode(String.self, forKey: .format)
        version = try c.decode(Int.self, forKey: .version)
        settings = try c.decode(RadioSceneSettings.self, forKey: .settings)
        soloedTX = try c.decodeIfPresent([UUID].self, forKey: .soloedTX) ?? []
        monitor = (try? c.decodeIfPresent(RadioSceneMonitor.self, forKey: .monitor)) ?? .single(nil)
        muted = try c.decodeIfPresent(Bool.self, forKey: .muted) ?? false
        volume = try c.decodeIfPresent(Float.self, forKey: .volume) ?? 0.5
        environmentRX = try c.decodeIfPresent(UUID.self, forKey: .environmentRX)
        sources = try c.decodeIfPresent([TXSourceReference].self, forKey: .sources) ?? []
    }

    enum SourceKind: String, Codable, Equatable {
        case audio
        case sstvImage
    }

    struct TXSourceReference: Codable, Equatable {
        let txID: UUID
        let kind: SourceKind
        let path: String
        let relativePath: String
        let name: String

        init(txID: UUID, kind: SourceKind, file: URL, session: URL) {
            self.txID = txID
            self.kind = kind
            let target = file.standardizedFileURL
            self.path = target.path
            self.name = target.lastPathComponent
            let base = session.deletingLastPathComponent().standardizedFileURL.pathComponents
            let parts = target.pathComponents
            let shared = zip(base, parts).prefix { $0 == $1 }.count
            self.relativePath = (Array(repeating: "..", count: base.count - shared) + parts.dropFirst(shared)).joined(separator: "/")
        }

        func resolve(relativeTo session: URL) -> URL? {
            let nearby = session.deletingLastPathComponent().appendingPathComponent(relativePath).standardizedFileURL
            let original = URL(fileURLWithPath: path)
            return [nearby, original].first { url in
                var directory: ObjCBool = false
                return FileManager.default.fileExists(atPath: url.path, isDirectory: &directory)
                    && !directory.boolValue
                    && FileManager.default.isReadableFile(atPath: url.path)
            }
        }
    }

    func validate() throws {
        guard format == Self.expectedFormat, (1...Self.currentVersion).contains(version) else {
            throw SessionError.unsupportedVersion
        }
        guard volume.isFinite, (0...1).contains(volume) else {
            throw SessionError.invalidParameters
        }
        try settings.validate()
    }

    static func peekFormat(at url: URL) -> String? {
        struct Header: Decodable { let format: String? }
        guard let data = try? Data(contentsOf: url),
              let header = try? JSONDecoder().decode(Header.self, from: data) else { return nil }
        return header.format
    }

    static func read(from url: URL) throws -> Self {
        let document = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
        try document.validate()
        return document
    }

    func write(to url: URL) throws {
        try validate()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(self).write(to: url, options: .atomic)
    }

    enum SessionError: LocalizedError {
        case unsupportedVersion
        case invalidParameters
        case busy

        var errorDescription: String? {
            switch self {
            case .unsupportedVersion: L("This radio session format or version is not supported.")
            case .invalidParameters: L("The radio session contains invalid parameters.")
            case .busy: L("Wait for media loading to finish.")
            }
        }
    }
}
