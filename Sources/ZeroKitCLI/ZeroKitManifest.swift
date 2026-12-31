import CryptoKit
import Darwin
import Foundation

/// Project manifest (`zerokit.json`) written by `zerokit init` and updated by `zerokit add`.
/// Tracks project metadata and SHA-256 content hashes of every copy-and-owned blueprint so
/// `zerokit diff` and AI agents can audit local customizations cleanly against upstream ZeroKit.
struct ZeroKitManifest: Codable {
    struct BlueprintEntry: Codable, Equatable {
        let name: String
        let slug: String
        let filename: String
        let relativePath: String?
        let sha256: String
        let installedAt: String
    }

    static let supportedSchemaVersion = 1

    var schemaVersion: Int = supportedSchemaVersion
    var zeroKitVersion: String = "2.0.0"
    var appName: String
    var platform: String
    var template: String
    var theme: String
    var blueprintsDir: String
    var blueprints: [BlueprintEntry]
    var bundleId: String? = nil
    var minMacOS: String? = nil
    var minIOS: String? = nil
    var teamId: String? = nil

    static let filename = "zerokit.json"

    static func sha256Hex(_ data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func iso8601Now() -> String {
        let fmt = ISO8601DateFormatter()
        fmt.formatOptions = [.withInternetDateTime]
        return fmt.string(from: Date())
    }

    private static func isRegularNonSymlinkFile(_ path: String) -> Bool {
        var st = stat()
        guard lstat(path, &st) == 0 else { return false }
        return (st.st_mode & S_IFMT) == S_IFREG
    }

    static func isSymlink(_ path: String) -> Bool {
        var st = stat()
        guard lstat(path, &st) == 0 else { return false }
        return (st.st_mode & S_IFMT) == S_IFLNK
    }

    /// Walks up from `dir` looking for a regular (non-symlink) `zerokit.json` manifest.
    static func findManifestURL(startingAt dir: URL) -> URL? {
        var cur = dir.standardizedFileURL
        for _ in 0..<8 {
            let candidate = cur.appendingPathComponent(filename)
            var st = stat()
            if lstat(candidate.path, &st) == 0 {
                // Reject symlinked manifests outright instead of silently walking past or following them
                guard (st.st_mode & S_IFMT) == S_IFREG else { return nil }
                return candidate
            }
            let parent = cur.deletingLastPathComponent()
            if parent.path == cur.path { break }
            cur = parent
        }
        return nil
    }

    /// Loads and strictly validates a regular (non-symlink) `zerokit.json` manifest (`schemaVersion == 1`).
    static func load(from url: URL) -> ZeroKitManifest? {
        guard isRegularNonSymlinkFile(url.path) else { return nil }
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(ZeroKitManifest.self, from: data),
              decoded.schemaVersion == supportedSchemaVersion else {
            return nil
        }
        return decoded
    }

    /// Validates that `rawRelative` is a safe relative path strictly contained inside `root`
    /// with no absolute prefix, `..`, `.`, control characters, or symlinked components.
    static func validatedRelativeSubpath(_ rawRelative: String, under root: URL) -> URL? {
        guard !rawRelative.isEmpty,
              !rawRelative.hasPrefix("/"),
              !rawRelative.hasPrefix("~"),
              !rawRelative.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) else {
            return nil
        }
        let comps = rawRelative.split(separator: "/", omittingEmptySubsequences: false)
        guard !comps.isEmpty else { return nil }
        let rootStd = root.standardizedFileURL
        var cur = rootStd
        for compSub in comps {
            let comp = String(compSub)
            guard !comp.isEmpty, comp != ".", comp != ".." else { return nil }
            cur = cur.appendingPathComponent(comp, isDirectory: true)
            if isSymlink(cur.path) { return nil }
        }
        let curStd = cur.standardizedFileURL
        let rootPrefix = rootStd.path.hasSuffix("/") ? rootStd.path : (rootStd.path + "/")
        guard curStd.path.hasPrefix(rootPrefix) else { return nil }
        return curStd
    }

    /// Validates that `raw` is a single regular filename component (no `/`, `.`, `..`, or control chars).
    static func validatedSingleFilename(_ raw: String) -> String? {
        guard !raw.isEmpty,
              raw != ".",
              raw != "..",
              !raw.contains("/"),
              !raw.contains("\\"),
              !raw.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) else {
            return nil
        }
        return raw
    }

    func encodedJSON() throws -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        var data = try enc.encode(self)
        data.append(0x0A)
        return data
    }

    mutating func upsertBlueprint(name: String, slug: String, filename: String, relativePath: String? = nil, payload: Data, replacingLegacyNames legacyNames: [String] = []) {
        let entry = BlueprintEntry(
            name: name,
            slug: slug,
            filename: filename,
            relativePath: relativePath,
            sha256: Self.sha256Hex(payload),
            installedAt: Self.iso8601Now()
        )
        if !legacyNames.isEmpty {
            let legacySet = Set(legacyNames)
            blueprints.removeAll { legacySet.contains($0.name) }
        }
        if let idx = blueprints.firstIndex(where: { $0.name == name }) {
            blueprints[idx] = entry
        } else {
            blueprints.append(entry)
            blueprints.sort { $0.name < $1.name }
        }
    }
}
