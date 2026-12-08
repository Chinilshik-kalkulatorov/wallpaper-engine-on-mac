import Foundation
import LibraryKit

// `windows scan`, `windows import` (increment 9, «Перенести с Windows…») and the console batches:
// `wanted console` and `wanted progress`.
extension LibraryCLI {
    // MARK: windows

    static func windows(_ raw: [String], _ context: Context) throws {
        guard let action = raw.first else { throw UsageError(message: "windows needs an action: scan or import") }
        let rest = Array(raw.dropFirst())
        switch action {
        case "scan": try windowsScan(rest, context)
        case "import": try windowsImport(rest, context)
        default: throw UsageError(message: "unknown windows action \(action)")
        }
    }

    static func windowsOptions(_ arguments: Arguments) throws -> WindowsTransferOptions {
        var options = WindowsTransferOptions()
        if let floor = try arguments.double("--floor-gib", range: 0...1_000_000) { options.floorBytes = Int64(floor * Double(ByteCount.gibibyte)) }
        options.configUser = arguments.value("--user")
        if arguments.has("--quick") { options.verification = .quick }
        if arguments.has("--copy") { options.allowClone = false }
        return options
    }

    static func windowsPaths(_ arguments: Arguments) throws -> [URL] {
        guard !arguments.positional.isEmpty else { throw UsageError(message: "name the copied folders or files") }
        return arguments.positional.map { folderURL($0) }
    }

    /// Prints the scan as JSON (always: the contract's `windows scan <path>… (JSON)`).
    static func windowsScan(_ raw: [String], _ context: Context) throws {
        let arguments = try Arguments(raw, values: ["--user", "--floor-gib"])
        let store = try context.openStore()
        let scan = try store.windowsScan(try windowsPaths(arguments), options: try windowsOptions(arguments))
        let document = try jsonText(scan)
        for line in document.split(separator: "\n", omittingEmptySubsequences: false) { context.output.line(String(line)) }
        if !scan.foundAnything { context.output.raise(exitNotFound) }
    }

    static func windowsImport(_ raw: [String], _ context: Context) throws {
        let arguments = try Arguments(raw, flags: ["--quick", "--copy"], values: ["--user", "--floor-gib"])
        let store = try context.openStore()
        let out = context.output
        let result = try store.windowsImport(try windowsPaths(arguments), options: try windowsOptions(arguments), progress: { step in
            guard !out.json, step.phase == .items || step.phase == .base, let current = step.current else { return }
            out.line("[\(step.done + 1)/\(step.total)] \(current)")
        })
        try out.emit(result)
        let scan = result.scan
        if !scan.foundAnything {
            out.say("nothing of Steam or Wallpaper Engine was found")
            for note in scan.notes { out.say("note: \(note.text)") }
            out.raise(exitNotFound)
            return
        }
        if let base = result.base { out.say("base installation: \(base.action.rawValue), \(base.fileCount) files, \(ByteCount.text(base.sizeBytes)), \(base.stockItems ?? 0) stock wallpapers") }
        for copied in result.copied {
            out.say("\(pad(copied.action.rawValue, 9)) \(pad(copied.key, 14)) \(copied.title.isEmpty ? copied.reference : copied.title) (\(ByteCount.text(copied.sizeBytes)))")
        }
        let inLibrary = scan.items.filter { $0.plan == .inLibrary }.count
        out.say("\(result.copied.filter { $0.action != .unchanged }.count) copied, \(inLibrary) already in the library")
        if let list = result.wantedList {
            out.say("wanted list windows: \(list.total) items (\(list.added) new, \(list.present) in the library); the download plan covers the rest")
        }
        for playlist in result.playlists {
            out.say("playlist \(playlist.name): \(playlist.created ? "made" : "existed"), \(playlist.added) added (\(playlist.wantedRows) not downloaded yet), \(playlist.leftOut) left out")
        }
        out.say("saved settings: \(result.settingsSaved.count) wallpapers; presets: \(result.presetsSaved)")
        if let index = result.recommendedSelection, index < result.selection.count {
            let entry = result.selection[index]
            out.say("shown on Windows (\(entry.monitor)): \(entry.playlist.map { "playlist \($0)" } ?? entry.itemKey ?? "nothing this library knows")\(entry.available ? "" : " (not in the library)"); not applied")
        }
        for note in scan.notes { out.say("note: \(note.text)") }
        for note in result.skipped { out.say("\(note.code.rawValue): \(note.text)") }
        if result.cancelled { out.say("cancelled") }
        if result.skipped.contains(where: { $0.code == .doesNotFit }) {
            out.raise(exitNoSpace)
        } else if !result.isComplete {
            out.raise(exitPartial)
        }
    }

    // MARK: wanted console, wanted progress

    /// Seconds since 1970, or an ISO 8601 moment (`2026-11-29T12:00:00Z`, `2026-11-29T15:00:00+03:00`).
    static func moment(_ text: String) throws -> Date {
        if let seconds = Double(text), seconds.isFinite, seconds >= 0 { return Date(timeIntervalSince1970: seconds) }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        if let date = formatter.date(from: text) { return date }
        throw UsageError(message: "\(text) is neither seconds since 1970 nor an ISO 8601 time such as 2026-11-29T12:00:00Z")
    }

    static func calibrationLine(_ calibration: ConsoleCalibration) -> String {
        switch calibration.mode {
        case .unknown: return "the console of Steam was not tried yet: the next line holds \(calibration.commandsPerLine) commands"
        case .batches: return "the console of Steam takes batches: a line holds up to \(calibration.commandsPerLine) commands (\(calibration.evidence ?? ""))"
        case .single: return "the console of Steam takes one command per line (\(calibration.evidence ?? ""))"
        }
    }

    static func wantedConsole(_ raw: [String], _ context: Context) throws {
        let action = raw.first ?? "show"
        let rest = Array(raw.dropFirst())
        let out = context.output
        let store = try context.openStore()
        switch action {
        case "show":
            guard rest.isEmpty else { throw UsageError(message: "wanted console show takes no arguments") }
            let calibration = try store.consoleCalibration()
            try out.emit(calibration)
            out.say(calibrationLine(calibration))
        case "reset":
            guard rest.isEmpty else { throw UsageError(message: "wanted console reset takes no arguments") }
            try store.resetConsoleCalibration()
            let calibration = try store.consoleCalibration()
            try out.emit(calibration)
            out.say(calibrationLine(calibration))
        case "set":
            guard rest.count == 1, let mode = ConsoleCalibration.Mode(rawValue: rest[0]) else {
                throw UsageError(message: "wanted console set needs one of \(ConsoleCalibration.Mode.allCases.map(\.rawValue).joined(separator: ", "))")
            }
            let calibration = try store.setConsoleCalibration(mode, evidence: mode == .unknown ? nil : "set by hand")
            try out.emit(calibration)
            out.say(calibrationLine(calibration))
        case "check":
            let arguments = try Arguments(rest, values: ["--since"])
            guard let since = arguments.value("--since") else { throw UsageError(message: "wanted console check needs --since <the moment the line was copied>") }
            var ids: [String] = []
            for text in arguments.positional {
                guard let id = WorkshopID.normalize(text) else { throw UsageError(message: "\(text) is not a Workshop id") }
                ids.append(id)
            }
            guard !ids.isEmpty else { throw UsageError(message: "wanted console check needs the ids of the copied line, in its order") }
            let check = try store.checkConsoleBatch(workshopIDs: ids, copiedAt: try moment(since), bridge: context.bridge(quietSeconds: nil))
            try out.emit(check)
            out.say("\(check.outcome.rawValue): \(check.seen.count) of \(check.workshopIDs.count) requested after the copy\(check.missing.isEmpty ? "" : " (not seen: \(check.missing.joined(separator: " ")))")")
            out.say(calibrationLine(check.calibration))
            if check.outcome == .noLog { out.raise(exitNotFound) } else if check.outcome != .batches && check.outcome != .single { out.raise(exitPartial) }
        default:
            throw UsageError(message: "unknown wanted console action \(action): show, check, set or reset")
        }
    }

    static func wantedProgress(_ raw: [String], _ context: Context) throws {
        let arguments = try Arguments(raw, values: planValues.union(["--since"]))
        guard arguments.positional.isEmpty else { throw UsageError(message: "wanted progress takes options only") }
        let since = try arguments.value("--since").map(moment)
        let store = try context.openStore()
        let plan = try PlanParameters(arguments).plan(in: store)
        let rows = try store.downloadProgress(plan: plan, bridge: context.bridge(quietSeconds: nil), since: since)
        let out = context.output
        try out.emit(rows)
        var counts: [DownloadProgress.State: Int] = [:]
        for row in rows {
            counts[row.state, default: 0] += 1
            out.say("\(pad(row.workshopID, 12)) \(pad(row.state.rawValue, 14)) \(row.result.map { row.state == .failed ? $0 : "" } ?? "")")
        }
        out.say(DownloadProgress.State.allCases.map { "\($0.rawValue) \(counts[$0] ?? 0)" }.joined(separator: ", "))
    }
}
