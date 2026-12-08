import Foundation

/// The three small files of the engine's own (vendor/mirage/Resources/WEAssets, written by the
/// mirage author, MIT): the copy shader pair that stands in for Wallpaper Engine's built-in "copy"
/// command, and the model of the bloom layer. They are compiled into the host so that the
/// executable does not depend on where the source tree is. A test compares them with the files in
/// vendor/mirage.
///
/// The engine's asset locator reads files, so they are written below the cache directory the
/// client named. Without a cache directory they are not available.
public enum EmbeddedEngineAssets {
    public static let files: [(path: String, text: String)] = [
        ("models/mirage/bloomlayer.json", """
            {
            \t"material": "materials/util/passthrough.json",
            \t"fullscreen": true,
            \t"passthrough": true
            }

            """),
        ("shaders/commands/copy.frag", """
            varying vec2 v_TexCoord;

            uniform sampler2D g_Texture0;

            void main() {
            \tgl_FragColor = texSample2D(g_Texture0, v_TexCoord);
            }

            """),
        ("shaders/commands/copy.vert", """
            // Virtual shader for effect passes declared as {"command":"copy"}, Wallpaper Engine
            // implements these internally, so no file for them ships in the assets folder.

            uniform mat4 g_ModelViewProjectionMatrix;

            attribute vec3 a_Position;
            attribute vec2 a_TexCoord;

            varying vec2 v_TexCoord;

            void main() {
            \tgl_Position = mul(vec4(a_Position, 1.0), g_ModelViewProjectionMatrix);
            \tv_TexCoord = a_TexCoord;
            }

            """),
    ]

    /// Writes the files below `<cacheDirectory>/engine-assets` (only those that are missing or
    /// differ) and returns that directory.
    public static func install(inCacheDirectory cacheDirectory: URL) throws -> URL {
        let root = cacheDirectory.appendingPathComponent("engine-assets", isDirectory: true)
        for file in files {
            let url = root.appendingPathComponent(file.path)
            let data = Data(file.text.utf8)
            if (try? Data(contentsOf: url)) == data { continue }
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        }
        return root
    }
}
