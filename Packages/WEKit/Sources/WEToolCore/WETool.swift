import Foundation
import WEKit

/// The commands of `wetool`, kept in a library so that tests can run them in-process.
public enum WETool {
    public static let exitSuccess: Int32 = 0
    /// A command ran and failed (bad file, unsafe archive, missing entry).
    public static let exitFailure: Int32 = 1
    /// The command line itself is wrong.
    public static let exitUsage: Int32 = 64

    public struct Result: Sendable, Equatable {
        public var exitCode: Int32
        public var output: String
        public var errorOutput: String
    }

    public static let usage = """
        wetool: inspect Wallpaper Engine items (project.json, PKG, TEX, scenes)

        usage:
          wetool info <item folder | video file> [--json]
          wetool pkg list <file.pkg> [--json]
          wetool pkg extract <file.pkg> <out dir> [--overwrite] [--skip-invalid] [--allow-overlap]
          wetool tex info <file.tex> [--json]
          wetool tex png <file.tex> <out.png> [--image N] [--level N] [--frame N] [--full]
          wetool tex payload <file.tex> <out file> [--image N] [--level N]
          wetool scan <item folder | file.pkg> [--assets <assets folder>] [--json]
          wetool help

        A texture inside a package can be named as <file.pkg>::<entry>, for example scene.pkg::materials/a.tex.
        Exit codes: 0 success, 1 the command failed, 64 wrong usage.

        """

    private struct UsageError: Error {
        let message: String
    }

    /// Runs one command line (without the program name) and returns what it printed.
    public static func run(_ arguments: [String]) -> Result {
        var output = ""
        var exitCode = exitSuccess
        var errorOutput = ""
        do {
            try dispatch(arguments, into: &output)
        } catch let error as UsageError {
            exitCode = exitUsage
            errorOutput = "wetool: \(oneLine(error.message))\n\n\(usage)"
        } catch let error as WEKitError {
            exitCode = exitFailure
            errorOutput = "wetool: error: \(oneLine(error.description))\n"
        } catch {
            exitCode = exitFailure
            errorOutput = "wetool: error: \(oneLine(error.localizedDescription))\n"
        }
        return Result(exitCode: exitCode, output: terminalSafe(output), errorOutput: terminalSafe(errorOutput))
    }

    /// Titles, names and paths come from untrusted files. Before anything is printed, these are
    /// replaced by spaces: control characters other than the line break (so that a crafted name
    /// cannot send escape sequences to the terminal), the line and paragraph separators U+2028 and
    /// U+2029, and the characters that reorder text for display (U+202A to U+202E, U+2066 to U+2069),
    /// with which a name could show something other than what it holds.
    ///
    /// Line breaks pass, because the output is made of lines. A line break inside a value from a
    /// file is removed earlier, where the line is put together (`emit`).
    public static func terminalSafe(_ text: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            let value = scalar.value
            let isControl = value < 0x20 || (value >= 0x7F && value <= 0x9F)
            let isSeparator = value == 0x2028 || value == 0x2029
            let isBidiControl = (value >= 0x202A && value <= 0x202E) || (value >= 0x2066 && value <= 0x2069)
            scalars.append((isControl && scalar != "\n") || isSeparator || isBidiControl ? " " : scalar)
        }
        return String(scalars)
    }

    /// The text without line breaks: each one becomes a space.
    static func oneLine(_ text: String) -> String {
        guard text.unicodeScalars.contains(where: { $0 == "\n" || $0 == "\r" }) else { return text }
        return text.replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
    }

    /// Appends exactly one line of text output. Every line of every command goes through here, so a
    /// line break inside a title, an entry name, a property name or any other value from a file
    /// cannot start a line of its own, wherever in the line the value is used.
    private static func emit(_ text: String, into output: inout String) {
        output += oneLine(text)
        output += "\n"
    }

    // MARK: Arguments

    private struct Arguments {
        var positional: [String] = []
        var flags: Set<String> = []
        var values: [String: String] = [:]

        init(_ raw: [String], flags allowedFlags: Set<String>, values allowedValues: Set<String>) throws {
            var index = 0
            var onlyPositional = false
            while index < raw.count {
                let argument = raw[index]
                index += 1
                if onlyPositional || !argument.hasPrefix("--") {
                    positional.append(argument)
                } else if argument == "--" {
                    onlyPositional = true
                } else if allowedFlags.contains(argument) {
                    flags.insert(argument)
                } else if allowedValues.contains(argument) {
                    guard index < raw.count else { throw UsageError(message: "\(argument) needs a value") }
                    values[argument] = raw[index]
                    index += 1
                } else {
                    throw UsageError(message: "unknown option \(argument)")
                }
            }
        }

        func expect(_ count: Int, _ what: String) throws {
            guard positional.count == count else {
                throw UsageError(message: positional.count < count ? "missing argument: \(what)" : "too many arguments")
            }
        }

        func integer(_ name: String) throws -> Int? {
            guard let text = values[name] else { return nil }
            guard let value = Int(text), value >= 0 else { throw UsageError(message: "\(name) needs a whole number, not \(text)") }
            return value
        }
    }

    private static func dispatch(_ arguments: [String], into output: inout String) throws {
        guard let command = arguments.first else { throw UsageError(message: "no command given") }
        let rest = Array(arguments.dropFirst())
        switch command {
        case "help", "--help", "-h":
            output += usage
        case "info":
            try info(rest, into: &output)
        case "pkg":
            guard let sub = rest.first else { throw UsageError(message: "pkg needs a subcommand: list or extract") }
            switch sub {
            case "list": try pkgList(Array(rest.dropFirst()), into: &output)
            case "extract": try pkgExtract(Array(rest.dropFirst()), into: &output)
            default: throw UsageError(message: "unknown pkg subcommand \(sub)")
            }
        case "tex":
            guard let sub = rest.first else { throw UsageError(message: "tex needs a subcommand: info, png or payload") }
            switch sub {
            case "info": try texInfo(Array(rest.dropFirst()), into: &output)
            case "png": try texPNG(Array(rest.dropFirst()), into: &output)
            case "payload": try texPayload(Array(rest.dropFirst()), into: &output)
            default: throw UsageError(message: "unknown tex subcommand \(sub)")
            }
        case "scan":
            try scan(rest, into: &output)
        default:
            throw UsageError(message: "unknown command \(command)")
        }
    }

    private static func url(_ path: String) -> URL {
        URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
    }

    private static func line(_ label: String, _ value: String, into output: inout String) {
        emit(label.padding(toLength: 18, withPad: " ", startingAt: 0) + value, into: &output)
    }

    private static func strings(_ values: [String]) -> JSONValue { .array(values.map { .string($0) }) }

    private static func optional(_ value: String?) -> JSONValue { value.map { .string($0) } ?? .null }

    // MARK: info

    private static func info(_ raw: [String], into output: inout String) throws {
        let arguments = try Arguments(raw, flags: ["--json"], values: [])
        try arguments.expect(1, "an item folder")
        let item = try WallpaperItem.resolve(path: url(arguments.positional[0]))
        let project = item.project

        let payloadKind: String
        let payloadPath: String?
        var payloadNote: String?
        switch item.payload {
        case .scenePackage(let package, let sceneFile):
            payloadKind = "scene package"
            payloadPath = package.path
            payloadNote = "scene description: \(sceneFile)"
        case .looseScene(let file):
            payloadKind = "loose scene"
            payloadPath = file.path
        case .video(let file):
            payloadKind = "video file"
            payloadPath = file.path
        case .web(let page):
            payloadKind = "web page"
            payloadPath = page.path
        case .application(let file):
            payloadKind = "Windows application (cannot run on macOS, never executed)"
            payloadPath = file?.path
        case .preset(let dependency):
            payloadKind = "preset"
            payloadPath = nil
            payloadNote = dependency.map { "values for Workshop item \($0)" } ?? "names no base item"
        case .missing(let reason):
            payloadKind = "missing"
            payloadPath = nil
            payloadNote = reason
        }

        if arguments.flags.contains("--json") {
            var properties: [JSONValue] = []
            for property in project.properties {
                var object = JSONObject()
                object["name"] = .string(property.name)
                object["type"] = .string(property.kind.rawValue)
                object["label"] = optional(property.label)
                object["default"] = property.rawDefault
                if let minimum = property.minimum { object["min"] = .double(minimum) }
                if let maximum = property.maximum { object["max"] = .double(maximum) }
                if let step = property.step { object["step"] = .double(step) }
                if !property.options.isEmpty {
                    object["options"] = .array(property.options.map { ["label": .string($0.label), "value": $0.value] })
                }
                if let condition = property.condition { object["condition"] = .string(condition) }
                properties.append(.object(object))
            }
            var root = JSONObject()
            root["kind"] = .string(project.kind.rawValue)
            root["kindSource"] = .string(project.kindSource.rawValue)
            root["type"] = optional(project.rawType)
            root["title"] = optional(project.title)
            root["file"] = optional(project.file)
            root["preview"] = optional(project.preview)
            root["previewPath"] = optional(item.previewURL?.path)
            root["description"] = optional(project.description)
            root["tags"] = strings(project.tags)
            root["contentRating"] = optional(project.contentRating)
            root["visibility"] = optional(project.visibility)
            root["workshopID"] = optional(project.workshopID)
            root["dependency"] = optional(project.dependency)
            root["preset"] = .object(JSONObject(project.presetValues.map { ($0.name, $0.value) }))
            root["supportsAudioProcessing"] = .bool(project.supportsAudioProcessing)
            root["bareMediaFile"] = .bool(item.isBareMediaFile)
            root["payload"] = ["kind": .string(payloadKind), "path": optional(payloadPath), "note": optional(payloadNote)]
            root["properties"] = .array(properties)
            root["issues"] = strings(item.issues)
            output += JSONValue.object(root).serialized() + "\n"
            return
        }

        line("kind:", project.kind.rawValue + (project.kindSource == .declaredType ? "" : " (from \(project.kindSource.rawValue))"), into: &output)
        if item.isBareMediaFile { line("", "bare media file, no project.json", into: &output) }
        line("title:", project.title ?? "(none)", into: &output)
        line("file:", project.file ?? "(none)", into: &output)
        line("payload:", payloadKind + (payloadPath.map { ": \($0)" } ?? ""), into: &output)
        if let payloadNote { line("", payloadNote, into: &output) }
        line("preview:", (project.preview ?? "(none)") + (project.preview != nil && item.previewURL == nil ? " (not found)" : ""), into: &output)
        line("tags:", project.tags.isEmpty ? "(none)" : project.tags.joined(separator: ", "), into: &output)
        line("content rating:", project.contentRating ?? "(none)", into: &output)
        line("workshop id:", project.workshopID ?? "(none)", into: &output)
        if let visibility = project.visibility { line("visibility:", visibility, into: &output) }
        if let dependency = project.dependency { line("dependency:", dependency, into: &output) }
        if project.supportsAudioProcessing { line("audio:", "supports audio processing", into: &output) }
        if let description = project.description, !description.isEmpty {
            let flat = description.replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: "\n", with: " ")
            line("description:", flat.count > 200 ? String(flat.prefix(200)) + "..." : flat, into: &output)
        }
        if !project.presetValues.isEmpty {
            emit("preset values (\(project.presetValues.count)):", into: &output)
            for value in project.presetValues {
                emit("  \(value.name) = \(value.value.serialized(pretty: false))", into: &output)
            }
        }
        emit("properties (\(project.properties.count)):", into: &output)
        for property in project.properties {
            var text = "  \(property.name)  [\(property.kind.rawValue)]"
            if let label = property.label { text += "  \"\(project.localized(label))\"" }
            if !property.rawDefault.isNull { text += "  default \(property.rawDefault.serialized(pretty: false))" }
            if let minimum = property.minimum, let maximum = property.maximum {
                text += "  range \(JSONValue.double(minimum).serialized())...\(JSONValue.double(maximum).serialized())"
            }
            if !property.options.isEmpty {
                text += "  options " + property.options.map { "\($0.label)=\($0.value.serialized(pretty: false))" }.joined(separator: ", ")
            }
            if let condition = property.condition { text += "  if \(condition)" }
            emit(text, into: &output)
        }
        for issue in item.issues { emit("note: \(issue)", into: &output) }
    }

    // MARK: pkg

    private static func pkgList(_ raw: [String], into output: inout String) throws {
        let arguments = try Arguments(raw, flags: ["--json"], values: [])
        try arguments.expect(1, "a package file")
        let archive = try PKGArchive(url: url(arguments.positional[0]))
        if arguments.flags.contains("--json") {
            let entries: [JSONValue] = archive.entries.map { entry in
                ["name": .string(entry.name), "offset": .int(Int64(entry.offset)), "length": .int(Int64(entry.length)),
                 "insideFile": .bool(entry.isInsideFile)]
            }
            let root: JSONValue = [
                "version": .string(archive.version), "fileSize": .int(Int64(archive.fileSize)),
                "dataStart": .int(Int64(archive.dataStart)), "entries": .array(entries),
            ]
            output += root.serialized() + "\n"
            return
        }
        emit("\(archive.version)  \(archive.entries.count) entries  payload at byte \(archive.dataStart)  file \(archive.fileSize) bytes", into: &output)
        emit("    offset      length  name", into: &output)
        var outside = 0
        for entry in archive.entries {
            let offset = String(entry.offset).leftPadded(to: 10)
            let length = String(entry.length).leftPadded(to: 10)
            emit("\(offset)  \(length)  \(entry.name)\(entry.isInsideFile ? "" : "   [outside the file]")", into: &output)
            if !entry.isInsideFile { outside += 1 }
        }
        if outside > 0 { emit("note: \(outside) entries lie outside the file (truncated or damaged package)", into: &output) }
    }

    private static func pkgExtract(_ raw: [String], into output: inout String) throws {
        let arguments = try Arguments(raw, flags: ["--overwrite", "--skip-invalid", "--allow-overlap"], values: [])
        try arguments.expect(2, "a package file and an output directory")
        let archive = try PKGArchive(url: url(arguments.positional[0]))
        var options = PKGArchive.ExtractOptions()
        options.overwrite = arguments.flags.contains("--overwrite")
        options.skipInvalidEntries = arguments.flags.contains("--skip-invalid")
        options.allowOverlappingEntries = arguments.flags.contains("--allow-overlap")
        let report = try archive.extract(to: url(arguments.positional[1]), options: options)
        emit("extracted \(report.filesWritten) files, \(report.bytesWritten) bytes", into: &output)
        for skipped in report.skipped {
            emit("skipped: \(skipped.reason)", into: &output)
        }
    }

    // MARK: tex

    /// Opens a `.tex` file, or an entry of a package written as `<file.pkg>::<entry>`.
    private static func openTexture(_ path: String) throws -> TEXImage {
        if !FileManager.default.fileExists(atPath: url(path).path), let separator = path.range(of: "::") {
            let archive = try PKGArchive(url: url(String(path[..<separator.lowerBound])))
            return try TEXImage(data: try archive.data(named: String(path[separator.upperBound...])))
        }
        return try TEXImage(url: url(path))
    }

    private static func describe(_ payload: TEXImage.Payload) -> String {
        switch payload {
        case .pixels(let format): return "pixels (\(format.displayName))"
        case .imageFile(let type): return "embedded image file (\(type.rawValue))"
        case .video(let container): return "embedded video (\(container.rawValue))"
        }
    }

    private static func describe(_ reading: TEXImage.TEXB4Reading, isMajority: Bool) -> String {
        let which = isMajority ? " (majority reading)" : " (fallback reading)"
        switch reading {
        case .notPresent: return "not present"
        case .zero: return "zero"
        case .mp4Flag: return "MP4 flag, a prelude before every level" + which
        case .ignoredValue: return "ignored, levels as in TEXB0003" + which
        case .variantRecords: return "variant records (fallback reading, one reference)"
        }
    }

    private static func texInfo(_ raw: [String], into output: inout String) throws {
        let arguments = try Arguments(raw, flags: ["--json"], values: [])
        try arguments.expect(1, "a texture file")
        let texture = try openTexture(arguments.positional[0])
        // The tables are shown even when the first level cannot be read (a damaged LZ4 block, for
        // example): that is when this command is needed most. The header may still say what the
        // level is meant to hold.
        var payload: TEXImage.Payload?
        var payloadError: String?
        if texture.firstMip != nil {
            do {
                payload = try texture.payload()
            } catch let error as WEKitError {
                payloadError = error.description
                payload = (try? texture.payloadWithoutExpanding()) ?? nil
            }
        }

        if arguments.flags.contains("--json") {
            var root = JSONObject()
            root["container"] = .string(String(format: "TEXV%04d", texture.containerVersion))
            root["info"] = .string(String(format: "TEXI%04d", texture.infoVersion))
            root["body"] = .string(String(format: "TEXB%04d", texture.bodyVersion))
            root["format"] = ["code": .int(Int64(texture.format.code)), "name": optional(texture.format.name),
                              "decodable": .bool(texture.format.isDecodable)]
            root["flags"] = ["raw": .int(Int64(texture.flags.rawValue)), "names": strings(texture.flags.names)]
            root["textureSize"] = [.int(Int64(texture.textureWidth)), .int(Int64(texture.textureHeight))]
            root["imageSize"] = [.int(Int64(texture.imageWidth)), .int(Int64(texture.imageHeight))]
            root["depth"] = .int(Int64(texture.depth))
            root["unknownHeaderValue"] = .int(Int64(texture.unknownHeaderValue))
            root["freeImageFormat"] = texture.freeImageFormat.map { .int(Int64($0)) } ?? .null
            root["texb4Extra"] = texture.texb4Extra.map { .int(Int64($0)) } ?? .null
            root["texb4Reading"] = .string(texture.texb4Reading.rawValue)
            root["texb4ReadingIsMajority"] = .bool(texture.texb4ReadingIsMajority)
            root["payload"] = optional(payload.map(describe))
            root["payloadError"] = optional(payloadError)
            root["images"] = .array(texture.images.map { mips in
                .array(mips.map { mip in
                    var object = JSONObject()
                    object["width"] = .int(Int64(mip.width))
                    object["height"] = .int(Int64(mip.height))
                    if mip.depth > 1 { object["depth"] = .int(Int64(mip.depth)) }
                    object["lz4"] = .bool(mip.isLZ4Compressed)
                    object["decompressedSize"] = mip.decompressedSize.map { .int(Int64($0)) } ?? .null
                    object["storedSize"] = .int(Int64(mip.storedSize))
                    object["offset"] = .int(Int64(mip.payloadRange.lowerBound))
                    if let prelude = mip.prelude {
                        object["prelude"] = [.int(Int64(prelude.first)), .int(Int64(prelude.second)), .string(prelude.json), .int(Int64(prelude.third))]
                    }
                    if !mip.patches.isEmpty { object["patches"] = .int(Int64(mip.patches.count)) }
                    return .object(object)
                })
            })
            if let table = texture.frameTable {
                root["frames"] = [
                    "version": .string(String(format: "TEXS%04d", table.version)),
                    "width": table.width.map { .int(Int64($0)) } ?? .null,
                    "height": table.height.map { .int(Int64($0)) } ?? .null,
                    "duration": .double(Double(table.duration)),
                    "frames": .array(table.frames.map { frame in
                        ["image": .int(Int64(frame.imageIndex)), "time": .double(Double(frame.frameTime)),
                         "x": .double(Double(frame.x)), "y": .double(Double(frame.y)),
                         "width": .double(Double(frame.width)), "widthY": .double(Double(frame.widthY)),
                         "heightX": .double(Double(frame.heightX)), "height": .double(Double(frame.height))]
                    }),
                ]
            }
            root["variants"] = .array(texture.variants.map { ["id": .int(Int64($0.id)), "key": .int(Int64($0.key)), "flags": .int(Int64($0.flags)), "json": .string($0.json)] })
            root["trailingBytes"] = .int(Int64(texture.trailingByteCount))
            root["issues"] = strings(texture.issues)
            output += JSONValue.object(root).serialized() + "\n"
            return
        }

        line("container:", String(format: "TEXV%04d TEXI%04d TEXB%04d", texture.containerVersion, texture.infoVersion, texture.bodyVersion), into: &output)
        line("format:", "\(texture.format.displayName) (code \(texture.format.code))" + (texture.format.isDecodable ? "" : ", not decodable here"), into: &output)
        line("flags:", String(format: "0x%X", texture.flags.rawValue) + (texture.flags.names.isEmpty ? "" : " (" + texture.flags.names.joined(separator: ", ") + ")"), into: &output)
        line("texture size:", "\(texture.textureWidth) x \(texture.textureHeight)" + (texture.depth > 1 ? " x \(texture.depth) slices" : ""), into: &output)
        line("image size:", "\(texture.imageWidth) x \(texture.imageHeight)", into: &output)
        if let declared = texture.freeImageFormat {
            line("FreeImage format:", "\(declared) (\(TEXImage.freeImageFormatName(declared)))", into: &output)
        }
        if let extra = texture.texb4Extra {
            line("TEXB0004 value:", "\(extra), read as: \(describe(texture.texb4Reading, isMajority: texture.texb4ReadingIsMajority))", into: &output)
        }
        if let payloadError {
            let declared = payload.map { "\(describe($0)) by the header; " } ?? ""
            line("payload:", "\(declared)unreadable (\(payloadError))", into: &output)
        } else {
            line("payload:", payload.map(describe) ?? "(no levels)", into: &output)
        }
        line("images:", "\(texture.images.count)", into: &output)
        for (imageIndex, mips) in texture.images.enumerated().prefix(8) {
            for (level, mip) in mips.enumerated() {
                var text = "  image \(imageIndex) level \(level): \(mip.width) x \(mip.height)"
                if mip.depth > 1 { text += " x \(mip.depth)" }
                text += ", \(mip.storedSize) bytes at \(mip.payloadRange.lowerBound)"
                if mip.isLZ4Compressed { text += ", LZ4 to \(mip.decompressedSize ?? 0)" }
                if let prelude = mip.prelude { text += ", prelude \(prelude.first) \(prelude.second) \(prelude.json.isEmpty ? "\"\"" : prelude.json) \(prelude.third)" }
                if !mip.patches.isEmpty { text += ", \(mip.patches.count) variant patches" }
                emit(text, into: &output)
            }
        }
        if texture.images.count > 8 { emit("  ... \(texture.images.count - 8) more images", into: &output) }
        if let table = texture.frameTable {
            var text = String(format: "TEXS%04d, %d frames, %.3f s", table.version, table.frames.count, table.duration)
            if let width = table.width, let height = table.height { text += ", frame size \(width) x \(height)" }
            line("frames:", text, into: &output)
            for (index, frame) in table.frames.enumerated().prefix(8) {
                emit("  frame \(index): image \(frame.imageIndex), \(frame.frameTime) s, origin (\(frame.x), \(frame.y)), edges (\(frame.width), \(frame.widthY)) (\(frame.heightX), \(frame.height))", into: &output)
            }
            if table.frames.count > 8 { emit("  ... \(table.frames.count - 8) more frames", into: &output) }
        }
        for variant in texture.variants {
            emit("variant: id \(variant.id), key \(variant.key), flags \(variant.flags), \(variant.json)", into: &output)
        }
        for issue in texture.issues { emit("note: \(issue)", into: &output) }
    }

    private static func texPNG(_ raw: [String], into output: inout String) throws {
        let arguments = try Arguments(raw, flags: ["--full"], values: ["--image", "--level", "--frame"])
        try arguments.expect(2, "a texture file and an output file")
        // The command line is checked completely before any file is opened.
        let frameIndex = try arguments.integer("--frame")
        let imageIndex = try arguments.integer("--image")
        let levelIndex = try arguments.integer("--level")
        if frameIndex != nil, imageIndex != nil || levelIndex != nil {
            throw UsageError(message: "--frame cannot be combined with --image or --level")
        }
        let texture = try openTexture(arguments.positional[0])
        let image: RGBAImage
        if let frameIndex {
            image = try texture.decodeFrame(frameIndex)
        } else if imageIndex != nil || levelIndex != nil || arguments.flags.contains("--full") {
            image = try texture.decodeRGBA(image: imageIndex ?? 0, level: levelIndex ?? 0)
        } else {
            image = try texture.decodePreview()
        }
        try image.writePNG(to: url(arguments.positional[1]))
        emit("wrote \(image.width) x \(image.height) PNG", into: &output)
    }

    private static func texPayload(_ raw: [String], into output: inout String) throws {
        let arguments = try Arguments(raw, flags: [], values: ["--image", "--level"])
        try arguments.expect(2, "a texture file and an output file")
        let imageIndex = try arguments.integer("--image") ?? 0
        let levelIndex = try arguments.integer("--level") ?? 0
        let texture = try openTexture(arguments.positional[0])
        let mip = try texture.mip(image: imageIndex, level: levelIndex)
        let bytes = try texture.levelBytes(of: mip)
        let target = url(arguments.positional[1])
        do {
            try bytes.write(to: target, options: .atomic)
        } catch {
            throw WEKitError.io("cannot write \(target.path): \(error.localizedDescription)")
        }
        emit("wrote \(bytes.count) bytes: \(describe(texture.payload(ofLevelBytes: bytes, mip: mip)))", into: &output)
    }

    // MARK: scan

    private static func scan(_ raw: [String], into output: inout String) throws {
        let arguments = try Arguments(raw, flags: ["--json"], values: ["--assets"])
        try arguments.expect(1, "an item folder or a package file")
        let report = try SceneScan.scan(path: url(arguments.positional[0]), assetsRoot: arguments.values["--assets"].map(url))

        if arguments.flags.contains("--json") {
            func counts(_ table: [String: Int]) -> JSONValue {
                .object(JSONObject(table.sorted { $0.key < $1.key }.map { ($0.key, .int(Int64($0.value))) }))
            }
            var root = JSONObject()
            root["source"] = .string(report.source)
            root["projectKind"] = optional(report.projectKind?.rawValue)
            root["packages"] = .array(report.packages.map { ["name": .string($0.name), "version": .string($0.version), "entries": .int(Int64($0.entryCount)), "payloadBytes": .int(Int64($0.payloadBytes))] })
            root["entryCount"] = .int(Int64(report.entryCount))
            root["entriesByKind"] = .object(JSONObject(report.entriesByKind.sorted { $0.key < $1.key }.map { ($0.key, ["count": .int(Int64($0.value.count)), "bytes": .int(Int64($0.value.bytes))]) }))
            root["sceneFile"] = optional(report.sceneFile)
            root["sceneVersion"] = report.sceneVersion.map { .int(Int64($0)) } ?? .null
            root["objectCount"] = .int(Int64(report.objectCount))
            root["objectKinds"] = counts(report.objectKinds)
            root["shaders"] = .array(report.shaders.map { ["name": .string($0.name), "inItem": .bool($0.isInItem), "inspected": .bool($0.wasInspected)] })
            root["effects"] = counts(report.effects)
            root["materials"] = strings(report.materials)
            root["particleFiles"] = strings(report.particleFiles)
            root["soundFiles"] = strings(report.soundFiles)
            root["fonts"] = strings(report.fonts)
            root["models"] = .array(report.modelFiles.map { ["name": .string($0.name), "stamps": strings($0.stamps.all), "puppet": .bool($0.isPuppet)] })
            root["mdlVersions"] = strings(report.mdlVersions)
            root["textures"] = [
                "count": .int(Int64(report.textures.count)), "containerVersions": counts(report.textures.containerVersions),
                "formats": counts(report.textures.formats), "sprites": .int(Int64(report.textures.sprites)),
                "videos": .int(Int64(report.textures.videos)), "embeddedImages": .int(Int64(report.textures.embeddedImages)),
                "nonZeroTEXB4": .int(Int64(report.textures.nonZeroTEXB4)),
                "failures": .object(JSONObject(report.textures.failures.sorted { $0.key < $1.key }.map { ($0.key, .string($0.value)) })),
            ]
            root["renderTargets"] = strings(report.renderTargets)
            root["unresolvedReferences"] = strings(report.unresolvedReferences)
            root["features"] = [
                "scripts": .bool(report.hasScripts), "scriptCount": .int(Int64(report.scriptCount)),
                "userBindings": .int(Int64(report.userBindingCount)), "particles": .bool(report.hasParticles),
                "puppets": .bool(report.hasPuppets), "textLayers": .bool(report.hasTextLayers),
                "models3D": .bool(report.has3DModels), "sound": .bool(report.hasSound),
                "audioResponse": .bool(report.hasAudioResponse),
                "uninspectedShaders": .int(Int64(report.uninspectedShaderCount)),
            ]
            root["audioEvidence"] = .array(report.audioEvidence.map { ["kind": .string($0.kind.rawValue), "file": .string($0.file), "detail": .string($0.detail)] })
            root["issues"] = strings(report.issues)
            output += JSONValue.object(root).serialized() + "\n"
            return
        }

        func yesNo(_ value: Bool) -> String { value ? "yes" : "no" }
        func table(_ values: [String: Int]) -> String {
            values.isEmpty ? "(none)" : values.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")
        }
        line("source:", report.source, into: &output)
        if let kind = report.projectKind { line("project kind:", kind.rawValue, into: &output) }
        for package in report.packages {
            line("package:", "\(package.name)  \(package.version)  \(package.entryCount) entries  \(package.payloadBytes) payload bytes", into: &output)
        }
        line("files:", "\(report.entryCount)", into: &output)
        for (kind, count) in report.entriesByKind.sorted(by: { $0.key < $1.key }) {
            emit("  \(kind.padding(toLength: 10, withPad: " ", startingAt: 0)) \(String(count.count).leftPadded(to: 6))  \(String(count.bytes).leftPadded(to: 12)) bytes", into: &output)
        }
        line("scene file:", report.sceneFile ?? "(not found)", into: &output)
        if let version = report.sceneVersion { line("scene version:", "\(version)", into: &output) }
        line("objects:", "\(report.objectCount): \(table(report.objectKinds))", into: &output)
        line("scripts:", "\(yesNo(report.hasScripts)) (\(report.scriptCount) scripted values)", into: &output)
        line("user bindings:", "\(report.userBindingCount)", into: &output)
        line("particles:", yesNo(report.hasParticles), into: &output)
        line("puppet models:", yesNo(report.hasPuppets), into: &output)
        line("text layers:", yesNo(report.hasTextLayers), into: &output)
        line("3D models:", yesNo(report.has3DModels), into: &output)
        line("sound:", yesNo(report.hasSound), into: &output)
        var audio = yesNo(report.hasAudioResponse)
        if report.uninspectedShaderCount > 0 {
            audio += " (\(report.uninspectedShaderCount) referenced shaders are not in the item and were not inspected)"
        }
        line("audio response:", audio, into: &output)
        for evidence in report.audioEvidence {
            emit("  \(evidence.kind.rawValue): \(evidence.detail) in \(evidence.file)", into: &output)
        }
        line("shaders:", report.shaders.isEmpty ? "(none)" : report.shaders.map { $0.name + ($0.isInItem ? " [in item]" : "") }.joined(separator: ", "), into: &output)
        line("effects:", table(report.effects), into: &output)
        if !report.modelFiles.isEmpty {
            emit("model files:", into: &output)
            for model in report.modelFiles {
                emit("  \(model.name): \(model.stamps.all.isEmpty ? "no stamps found" : model.stamps.all.joined(separator: " "))\(model.isPuppet ? "  [puppet]" : "")", into: &output)
            }
        }
        var textureText = "\(report.textures.count)"
        if report.textures.count > 0 {
            textureText += ": \(table(report.textures.containerVersions)); formats: \(table(report.textures.formats)); sprites \(report.textures.sprites), videos \(report.textures.videos), embedded images \(report.textures.embeddedImages), non-zero TEXB0004 value \(report.textures.nonZeroTEXB4)"
        }
        line("textures:", textureText, into: &output)
        for (name, reason) in report.textures.failures.sorted(by: { $0.key < $1.key }) {
            emit("  unreadable texture \(name): \(reason)", into: &output)
        }
        if !report.fonts.isEmpty { line("fonts:", report.fonts.joined(separator: ", "), into: &output) }
        if !report.soundFiles.isEmpty { line("sound files:", report.soundFiles.joined(separator: ", "), into: &output) }
        if !report.unresolvedReferences.isEmpty {
            emit("not in the item (expected in the shared assets tree): \(report.unresolvedReferences.count)", into: &output)
            for reference in report.unresolvedReferences.prefix(40) { emit("  \(reference)", into: &output) }
            if report.unresolvedReferences.count > 40 { emit("  ... \(report.unresolvedReferences.count - 40) more", into: &output) }
        }
        for issue in report.issues { emit("note: \(issue)", into: &output) }
    }
}

extension String {
    fileprivate func leftPadded(to length: Int) -> String {
        count >= length ? self : String(repeating: " ", count: length - count) + self
    }
}
