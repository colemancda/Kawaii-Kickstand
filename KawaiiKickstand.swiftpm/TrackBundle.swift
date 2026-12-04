import Foundation

/// Version 1 .swtrack folder. All course-specific data and assets are relative to this folder.
struct TrackBundleManifest: Decodable {
    struct Scenery: Decodable {
        struct Placement: Decodable {
            let position: [Float]
            let rotationY: Float?
            let scale: Float?
            /// Optional horizontal multiplier for a broader silhouette at the same height.
            let widthScale: Float?
        }
        struct Waterfall: Decodable {
            let lip: [Float]
            let width: Float
            let drop: Float
            let cyclesPerSecond: Float
            let phase: Float
        }
        let waterfalls: [Waterfall]?
        let model: String
        let placements: [Placement]
    }
    let format: String
    let version: Int
    let id: String
    let name: String
    let course: String
    let data: String
    let panorama: String?
    let surfaceColors: [String: String]?
    let scenery: [Scenery]
}

enum TrackBundleError: LocalizedError {
    case missing(String), invalid(String), unsupported(Int)
    var errorDescription: String? {
        switch self {
        case .missing(let name): return "Track bundle is missing \(name)."
        case .invalid(let text): return "Invalid track bundle: \(text)."
        case .unsupported(let version): return "Unsupported .swtrack version \(version)."
        }
    }
}

struct TrackBundle {
    let root: URL
    let manifest: TrackBundleManifest

    static func bundled(_ id: String) throws -> TrackBundle {
        guard let directory = Bundle.main.url(forResource: "Tracks", withExtension: nil) else { throw TrackBundleError.missing("Tracks folder") }
        return try open(directory.appendingPathComponent("\(id).swtrack", isDirectory: true), expectedID: id)
    }

    static func open(_ root: URL, expectedID: String? = nil) throws -> TrackBundle {
        let file = root.appendingPathComponent("manifest.json")
        guard FileManager.default.fileExists(atPath: file.path) else { throw TrackBundleError.missing("manifest.json") }
        let manifest = try JSONDecoder().decode(TrackBundleManifest.self, from: Data(contentsOf: file))
        guard manifest.format == "swtrack" else { throw TrackBundleError.invalid("wrong format") }
        guard manifest.version == 1 else { throw TrackBundleError.unsupported(manifest.version) }
        if let expectedID, manifest.id != expectedID { throw TrackBundleError.invalid("course ID does not match folder") }
        let bundle = TrackBundle(root: root, manifest: manifest)
        _ = try bundle.file(manifest.course)
        _ = try bundle.file(manifest.data)
        for asset in manifest.scenery { _ = try bundle.file(asset.model) }
        return bundle
    }

    /// Reject absolute paths, traversal and symlinks that escape the track folder.
    func file(_ relative: String) throws -> URL {
        let parts = relative.split(separator: "/", omittingEmptySubsequences: false)
        guard !relative.hasPrefix("/"), !parts.isEmpty,
              parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            throw TrackBundleError.invalid("asset path \(relative)")
        }
        let base = root.standardizedFileURL.resolvingSymlinksInPath()
        let result = root.appendingPathComponent(relative).standardizedFileURL.resolvingSymlinksInPath()
        guard result.path.hasPrefix(base.path + "/") else { throw TrackBundleError.invalid("asset outside track folder") }
        guard FileManager.default.fileExists(atPath: result.path) else { throw TrackBundleError.missing(relative) }
        return result
    }
}
