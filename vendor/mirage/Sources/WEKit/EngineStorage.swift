// Driftglass local addition (not part of upstream mirage). See ../../PROVENANCE.md, change (a).
import Foundation

/// Where the engine may write. Nothing in this package picks a location by itself: until the
/// embedding process calls `configure`, every disk cache is off and script storage lives in
/// memory only.
public enum EngineStorage {
    private static let lock = NSLock()
    private static var cache: URL?
    private static var scripts: URL?

    /// `cacheDirectory` receives `shaders/` (compiled shader programs), `audio/` (sound clips
    /// extracted from a package) and `video/` (the MP4 of a video texture while it plays).
    /// `scriptStorageDirectory` receives one JSON file per wallpaper with the `localStorage` of its
    /// scripts. Either may be nil, which switches that kind of writing off.
    public static func configure(cacheDirectory: URL?, scriptStorageDirectory: URL?) {
        lock.lock(); defer { lock.unlock() }
        cache = cacheDirectory?.standardizedFileURL
        scripts = scriptStorageDirectory?.standardizedFileURL
    }

    public static var cacheDirectory: URL? {
        lock.lock(); defer { lock.unlock() }
        return cache
    }

    public static var scriptStorageDirectory: URL? {
        lock.lock(); defer { lock.unlock() }
        return scripts
    }

    /// A subdirectory of the cache directory, created on demand. Nil when no cache directory was
    /// configured or it cannot be created.
    public static func cacheSubdirectory(_ name: String) -> URL? {
        guard let base = cacheDirectory else { return nil }
        let directory = base.appendingPathComponent(name, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            return nil
        }
        return directory
    }
}
