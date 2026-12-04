import Foundation

enum TVExecutableResolver {
    // Finder-launched apps generally inherit launchd's PATH, which omits Homebrew.
    // Prefer the caller's PATH, then check the usual external-tool locations.
    static let fallbackDirectories = ["/opt/homebrew/bin", "/usr/local/bin", "/opt/local/bin"]

    static func find(_ name: String, path: String,
                     fallbackDirectories: [String] = fallbackDirectories) -> URL? {
        let directories = path.split(separator: ":").map(String.init) + fallbackDirectories
        return directories.lazy.compactMap { executable(name, in: $0) }.first
    }

    static func candidates(_ name: String, path: String,
                           fallbackDirectories: [String] = fallbackDirectories) -> [URL] {
        let directories = path.split(separator: ":").map(String.init) + fallbackDirectories
        var seen: Set<URL> = []
        return directories.compactMap { directory in
            guard let url = executable(name, in: directory),
                  seen.insert(url.resolvingSymlinksInPath()).inserted else { return nil }
            return url
        }
    }

    private static func executable(_ name: String, in directory: String) -> URL? {
        let url = URL(fileURLWithPath: directory, isDirectory: true).appendingPathComponent(name)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
              !isDirectory.boolValue, FileManager.default.isExecutableFile(atPath: url.path) else { return nil }
        return url
    }
}
