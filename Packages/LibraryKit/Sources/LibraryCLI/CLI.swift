import Foundation
import LibraryKit

/// The commands of `driftglass-library`, kept in a library so that tests can run them in-process.
public enum LibraryCLI {
    public static let exitSuccess: Int32 = 0
    /// The command failed; the reason is on standard error.
    public static let exitFailure: Int32 = 1
    /// The command ran, and part of the work was not done or a check found problems (a download
    /// that is not complete yet, an item that failed, a list with lines that are not ids, a
    /// verification that found a difference).
    public static let exitPartial: Int32 = 2
    /// What was named does not exist (an item key, a list, a collection, the Steam folder).
    public static let exitNotFound: Int32 = 3
    /// An import was refused because it would leave too little free space.
    public static let exitNoSpace: Int32 = 4
    /// A request to the Steam Web API failed.
    public static let exitNetwork: Int32 = 5
    /// A path inside a Steam folder that is not on the allow-list.
    public static let exitSteamDenied: Int32 = 6
    /// Another process holds the import lock of the library.
    public static let exitBusy: Int32 = 7
    /// A public page of the Workshop does not have the shape the catalogue knows («Steam изменил
    /// формат страницы Мастерской»).
    public static let exitFormatChanged: Int32 = 8
    /// The command line itself is wrong.
    public static let exitUsage: Int32 = 64

    public struct Result: Sendable, Equatable {
        public var exitCode: Int32
        public var output: String
        public var errorOutput: String
    }

    /// Where the command gets its surroundings from. Tests replace the parts they need.
    public struct Environment: Sendable {
        /// The library root when `--library` is not given.
        public var libraryRoot: URL = LibraryPaths.defaultRoot
        /// The Steam root when `--steam-root` is not given.
        public var steamRoot: URL = SteamGate.defaultSteamRoot
        public var storeOptions = LibraryStore.Options()
        public var clientConfiguration = WorkshopClient.Configuration()
        public var bridgePolicy = SteamBridge.Policy()
        public var now: @Sendable () -> Date = { Date() }
        public var sleep: @Sendable (Double) async -> Void = { seconds in
            guard seconds > 0 else { return }
            try? await Task.sleep(for: .milliseconds(Int(seconds * 1000)))
        }
        /// Whether a Steam client runs (`steam client`, `subscriptions sync`, `downloads`). Tests replace it.
        public var steamIsRunning: @Sendable () -> Bool = { ProcessList.steamClientIsRunning() }
        /// Answers the Workshop catalogue's requests (`workshop …`). Nil: the network, as rule 6 of
        /// the increment 11 contract allows it. Tests give an in-memory transport.
        public var workshopTransport: (any WorkshopTransport)?
        public var workshopNetwork = WorkshopNetworkTransport.Configuration()
        /// Asked between the passes of `steam watch`; true ends the watch.
        public var shouldStop: @Sendable () -> Bool = { false }
        /// Receives every line of text output as it is produced (for `steam watch`).
        public var liveOutput: (@Sendable (String) -> Void)?

        public init() {}

        /// The environment of a real run: `DRIFTGLASS_LIBRARY_ROOT` and `DRIFTGLASS_STEAM_ROOT`
        /// replace the defaults.
        public static func process() -> Environment {
            var environment = Environment()
            let variables = ProcessInfo.processInfo.environment
            if let root = variables["DRIFTGLASS_LIBRARY_ROOT"], !root.isEmpty {
                environment.libraryRoot = URL(fileURLWithPath: (root as NSString).expandingTildeInPath, isDirectory: true)
            }
            if let root = variables["DRIFTGLASS_STEAM_ROOT"], !root.isEmpty {
                environment.steamRoot = URL(fileURLWithPath: (root as NSString).expandingTildeInPath, isDirectory: true)
            }
            return environment
        }
    }

    public static let usage = """
        driftglass-library: the Driftglass wallpaper library

        usage: driftglass-library [--library <folder>] [--steam-root <folder>] [--min-free-gib <n>] [--json] <command>

        library
          status
          list   [filters] [--sort title|added|size|recent] [--limit N]
          search <text> [filters] [--sort relevance|title|added|size|recent] [--limit N]
                 filters: --kind scene|video|web|application|preset|unknown (repeatable), --tag <tag> (repeatable),
                          --favourite, --collection <name>, --rating <rating> (repeatable), --present, --missing,
                          --origin workshop|stock|local
          info   <key>
          tags
          import <item folder | base installation folder>... [--workshop-id <id>] [--quick] [--copy] [--force]
          remove <key>... [--forget]          remove our copy (never the source); --forget also drops the record
          remove --base
          rescan [<key>...]
          verify [<key>...] [--base] [--quick]

        favourites, collections, history, settings
          favourites [list] | favourites add <key>... | favourites remove <key>...
          collections [list] | collections create <name> | collections delete <name> | collections rename <old> <new>
          collections show <name> | collections add <name> <key>... | collections remove <name> <key>...
          history [list] [--limit N] | history add <key> [--display <id>] | history clear
          settings show <key> | settings reset <key>
          settings set <key> [--volume 0..1] [--muted on|off] [--rate 0.1..4] [--scaling fill|fit|stretch|center] [--background "r g b"]
                             [--flip on|off] [--fps 10..120] [--engine <name>|auto] [--unset-option <option>]...
                             [--network on|off] [--property name=value]... [--unset name]...

        playlists (ordered lists the agent plays; the window app hands them to the agent)
          a playlist is a saved one, named <name>, or the playlist of a display, named --display <uuid>
          playlists [list] [--displays]       the saved playlists; --displays: the playlists of the displays
          playlists show <name> | playlists show --display <uuid>        the playlist and its entries in order
          playlists save <name> --from-display <uuid>                    «Сохранить»: the display's playlist under a name (overwrites)
          playlists save <name> [playlist settings] [<key>...]           makes or changes a saved playlist; keys replace its entries
          playlists save --display <uuid> [playlist settings] [<key>...] the same for the playlist of a display
                    with keys: [--day-ends <fraction or HH:MM or ->,...]  the day markers of the entries (mode daytime)
                    all or nothing: a key or a marker that is refused changes and makes nothing
          playlists load <name> --display <uuid>                         «Загрузить»: a copy of a saved playlist replaces the display's
                    (at most 1000 entries; exit 2 when the saved playlist holds more)
          playlists delete <name> | playlists delete --display <uuid>
          playlists rename <old> <new>
          playlists create <name> [--from-collection <collection>] [playlist settings]
          playlists set <name> [playlist settings]
                    playlist settings: --order sequence|shuffle, --mode timer|daily|manual|logon|daytime|weekday,
                                       --interval <seconds, 10..86400>, --times HH:MM[,HH:MM...], --transition none|fade,
                                       --transition-seconds 0.2..5, --begin-first on|off, --intro on|off,
                                       --change-on-video-end on|off, --change-while-paused on|off
          playlists add <name> <key>... [--repeat] | playlists remove <name> <key>... | playlists move <name> <key> <position from 1>

        filters (the tab «Установлено»: Wallpaper Engine's filter column, order, page size and tile size)
          filters [get]                       the stored state: browser.filterinfo.installed, browser.viewiconsize, browser.resultsperpage
          filters set [--state <JSON object in Wallpaper Engine's shape>] [--reset]
                      [--sort name|rating|favorite|filesize|subscriptiondate|updatedate] [--descending on|off]
                      [--on <group>:<tag>]... [--off <group>:<tag>]... [--only <utility tag>]... [--not-only <utility tag>]...
                      [--view small|medium|large] [--per-page 50|100|200]
                      groups: categorytags, typetags, ratingtags, resolutiontags, sourcetags, tags, presencetags
          filters page [--page N] [--search <text>] [--favourites] [--collection <name>]      one page as the stored state shows it

        Steam (read-only; only the allow-listed files and folders are opened)
          steam scan   [--quiet-seconds N] [--depot-quiet-seconds N]
          steam import [<workshop id>...] [--no-base] [--include-removed] [--quiet-seconds N] [--depot-quiet-seconds N] [--quick] [--copy] [--force]
          steam watch  [--interval N] [--quiet-seconds N] [--depot-quiet-seconds N] [--duration N] [--passes N] [--quick] [--copy]
          steam client                        the Steam client's own Workshop: is the row installed and patched, what it is fetching

        subscriptions and downloads (the Steam client downloads; the library follows it and never downloads itself)
          subscriptions [list] [--state subscribed|pending-subscribe|pending-unsubscribe|unsubscribed|gone]...
          subscriptions sync                  reads the client's list and the wanted lists; marks, never deletes without his own unsubscribe
          subscriptions check                 «Сверить подписки со Steam»: one pass (the importer included) and a report; nothing deleted
          downloads [list] [--all] [--no-sync]        the jobs that are not done or cancelled (--all: every row)
          downloads add <workshop id>... [--display <id>]      a pending-subscribe job: waits for his click in Steam
          downloads cancel <workshop id>...

        wanted lists
          wanted import <file>... [--list <name>] [--kind subscriptions|favourites|own|collection|custom] [--append] [--no-favourites]
                        files: Safari "Page Source" (.html), Safari "Web Archive" (.webarchive), or text with ids or addresses
          wanted import --collection <id or address> [--list <name>] [--as-collection <name>]      (uses the Steam Web API)
          wanted lists | wanted show <list> | wanted delete <list>
          wanted plan     [--list <name>]... [--order favourites-first|size|list] [--floor-gib N] [--free-gib N] [--base-reserve-mib N] [--all-rows]
          wanted commands [--format console|steamcmd] [--list <name>]... [--order ...] [--fits-only] [--limit N]
                          [--command workshop_download_item|download_item] [--per-file N] [--install-dir <folder>] [--out <folder>]
                          [--per-line N|auto]      console lines of up to N commands joined by "; " (auto: what the calibration found)
          wanted console [show] | wanted console check --since <time> <id>... | wanted console set batches|single|unknown | wanted console reset
                          whether the Steam console runs every command of one line, from workshop_log.txt after a copy
          wanted progress [--list <name>]... [--since <time>]      per item: requested, downloading, downloaded, imported, failed
                          <time>: seconds since 1970 or ISO 8601 (2026-11-29T12:00:00Z)

        Windows («Перенести с Windows…»: files copied from the Windows PC; read only, nothing outside them is opened)
          windows scan   <folder or file>... [--user <Windows user>] [--floor-gib N]      prints JSON
          windows import <folder or file>... [--user <Windows user>] [--floor-gib N] [--quick] [--copy]
                          item folders through the importer, the base installation, the wanted list windows (the acf's subscriptions),
                          playlists, saved settings and presets; what each monitor showed is printed, never applied

        Workshop metadata (Steam Web API without a key; only item ids are sent)
          metadata refresh [<workshop id>...] [--all] [--stale-hours N] [--previews] [--preview-cache-mib N]
          metadata show <workshop id>

        Workshop catalogue (Steam's public pages, signed out; one request a second; nothing is downloaded)
          workshop browse [--sort top_rated|trend_year|trend_month|trend_week|trend_today|most_recent|last_updated|subscriptions]
                          [--page 1..1000] [--search <text>] [--exact] [--require <tag>]... [--exclude <tag>]...
                          [--presets-of <workshop id>] [--collections] [--created-from <s>] [--created-until <s>] [--stored]
                          without --stored: a fresh installation's filter (only Everyone); with it: the library's saved filter
          workshop item <workshop id or address> [--page-only] [--save]      the item page; the keyless API when the page cannot be used
          workshop author <public Steam id of 17 digits> [--page N]
          workshop filter [--sort <name>] [--on <group>:<tag>]... [--off <group>:<tag>]... [--reset] [--age-confirmed on|off]
                          the stored state of the Workshop tab (browser.filterinfo.workshop, browser.agegateconfirmed)
          workshop check  [--requests 1..12] [--pace <seconds, 1.5 or more>] [--search <text>] [--save-pages <folder>] [--report-json <file>]
                          the live shape check: Approved and Everyone only, texts only, at most 12 requests
          workshop parse  browse|item|author <saved page> [--id <workshop id>] [the options of browse]      no network
          workshop speed  [the options of browse] [--pictures 0..29] [--requests 1..30] [--cache <folder>]
                          times one page and the first frames of its first Everyone thumbnails (Approved only; nothing kept
                          unless --cache names a folder for the disk cache; no picture is written anywhere else)

        «Рекомендации» (round 3; rows of public browse queries, each one request, 20 of its 30; always Wallpaper and Everyone)
          explore [rows] [--followed]         the rows as the library's state makes them (no network)
          explore fetch <row id>              one row: its 20 tiles (the network; blocked authors left out)
          explore state                       browser.explore in Wallpaper Engine's shape
          explore follow <row id> on|off | explore rate <row id> like|dislike|none
          explore add keyword|author|collection <value> [--sort <name>] | explore remove <custom:n>

        related wallpapers (round 3; the network, signed out)
          related presets <workshop id> [--page N] [--count]      the presets query (childpublishedfileid); --count: N only
          related author <public Steam id> [--sort published_desc|published_votes|last_updated] [--page N]
          related collection <workshop id or address> [--limit N]
          related blocked | related block <public Steam id> [--name <name>] | related unblock <public Steam id>

        updates (round 3; the Steam client updates his items itself; nothing is downloaded here)
          updates [marks]                     the marks from one look at the client and the stored details (no network)
          updates check [--no-api]            the client, then the keyless details of the items it does not hold
          updates auto [on|off]               «Обновлять автоматически»
          updates apply <workshop id>         «Обновить»: take the client's newer copy of one item now

        profiles, hot keys, application rules, the first-run wizard (round 3)
          profiles [list] | profiles show <name> | profiles delete <name> | profiles rename <old> <new>
          profiles save <name> [--layout separate|clone|span] [--wallpaper <display>=<item key>[@<preset>]]... [--playlist-of <display>]...
          profiles load <name>                the display playlists become the profile's; prints what to send the agent
          profiles hotkeys [list] | profiles hotkeys set --action <a> --key <code> [--mod control|option|shift|command]... [--value V] [--location <display>]
          profiles hotkeys remove --action <a> [--value V] [--location <display>]
          profiles apprules [list] | profiles apprules add --app <bundle id> --name <name> --condition <c> --action <a> [--target T]
          profiles apprules remove <index> | profiles apprules move <from> <to>
          profiles wizard [show] | profiles wizard set on|off

        version (or --version)                the version of this program; no library is opened

        Exit codes: 0 success, 1 failed, 2 partly done or problems found, 3 not found, 4 not enough free space,
        5 network, 6 Steam folder access refused, 7 library busy, 8 a Workshop page changed its format, 64 wrong usage.

        """

    struct UsageError: Error {
        let message: String
    }

    // MARK: Output

    /// Titles, names and paths come from untrusted files and pages. Control characters, the line
    /// and paragraph separators and the characters that reorder text for display are replaced by
    /// spaces before anything is printed.
    public static func terminalSafe(_ text: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            let value = scalar.value
            let isControl = value < 0x20 || (value >= 0x7F && value <= 0x9F)
            let isSeparator = value == 0x2028 || value == 0x2029
            let isBidiControl = (value >= 0x202A && value <= 0x202E) || (value >= 0x2066 && value <= 0x2069) || value == 0x200E || value == 0x200F
            scalars.append((isControl && scalar != "\n") || isSeparator || isBidiControl ? " " : scalar)
        }
        return String(scalars)
    }

    static func oneLine(_ text: String) -> String {
        guard text.unicodeScalars.contains(where: { $0 == "\n" || $0 == "\r" }) else { return text }
        return text.replacingOccurrences(of: "\r\n", with: " ").replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")
    }

    /// JSON text in which the characters that `terminalSafe` removes are written as `\\uXXXX`.
    /// They can only occur inside strings, so the text stays the same JSON.
    static func jsonSafe(_ text: String) -> String {
        var result = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            let value = scalar.value
            let unsafe = (value >= 0x7F && value <= 0x9F) || value == 0x2028 || value == 0x2029
                || (value >= 0x202A && value <= 0x202E) || (value >= 0x2066 && value <= 0x2069) || value == 0x200E || value == 0x200F
            if unsafe {
                result.append(contentsOf: String(format: "\\u%04x", value).unicodeScalars)
            } else {
                result.append(scalar)
            }
        }
        return String(result)
    }

    static func jsonText<T: Encodable>(_ value: T, pretty: Bool = true) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = pretty ? [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes] : [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(value)
        return jsonSafe(String(decoding: data, as: UTF8.self))
    }

    final class Output {
        private(set) var text = ""
        var exitCode: Int32 = LibraryCLI.exitSuccess
        let json: Bool
        private let live: (@Sendable (String) -> Void)?

        init(json: Bool, live: (@Sendable (String) -> Void)?) {
            self.json = json
            self.live = live
        }

        /// Appends exactly one line. A line break inside a value cannot start a line of its own.
        func line(_ value: String = "") {
            let safe = LibraryCLI.terminalSafe(LibraryCLI.oneLine(value))
            text += safe + "\n"
            live?(safe)
        }

        /// One line of text in text mode; nothing in JSON mode.
        func say(_ value: String = "") {
            if !json { line(value) }
        }

        /// The JSON document of the command, in JSON mode.
        func emit<T: Encodable>(_ value: T) throws {
            guard json else { return }
            let document = try LibraryCLI.jsonText(value)
            text += document + "\n"
            live?(document)
        }

        /// One JSON object on one line (for the events of `steam watch`).
        func emitLine<T: Encodable>(_ value: T) throws {
            guard json else { return }
            let document = try LibraryCLI.jsonText(value, pretty: false)
            text += document + "\n"
            live?(document)
        }

        func raise(_ code: Int32) {
            if exitCode == LibraryCLI.exitSuccess { exitCode = code }
        }
    }

    // MARK: Arguments

    struct Arguments {
        var positional: [String] = []
        var flags: Set<String> = []
        var values: [String: [String]] = [:]

        init(_ raw: [String], flags allowedFlags: Set<String> = [], values allowedValues: Set<String> = []) throws {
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
                    values[argument, default: []].append(raw[index])
                    index += 1
                } else {
                    throw UsageError(message: "unknown option \(argument)")
                }
            }
        }

        func has(_ flag: String) -> Bool { flags.contains(flag) }
        func value(_ name: String) -> String? { values[name]?.last }
        func all(_ name: String) -> [String] { values[name] ?? [] }

        func int(_ name: String, range: ClosedRange<Int> = 0...Int.max) throws -> Int? {
            guard let text = value(name) else { return nil }
            guard let number = Int(text), range.contains(number) else {
                throw UsageError(message: "\(name) needs a whole number from \(range.lowerBound)\(range.upperBound == Int.max ? "" : " to \(range.upperBound)")")
            }
            return number
        }

        func double(_ name: String, range: ClosedRange<Double>) throws -> Double? {
            guard let text = value(name) else { return nil }
            guard let number = Double(text), number.isFinite, range.contains(number) else {
                throw UsageError(message: "\(name) needs a number from \(range.lowerBound) to \(range.upperBound)")
            }
            return number
        }
    }

    struct Context {
        let environment: Environment
        let output: Output
        let libraryRoot: URL
        let steamRoot: URL
        let minimumFreeBytes: Int64?

        /// The gate for everything this run writes or imports by hand: the Steam folder it looks
        /// at, the folder inside the client bundle, every library folder that `libraryfolders.vdf`
        /// names (the same list the bridge searches) and the real Steam folder of the account.
        func writeGate() -> SteamGate {
            var gate = SteamGate(steamRoot: steamRoot)
            gate.addLibraryFolders()
            return gate
        }

        func openStore() throws -> LibraryStore {
            var options = environment.storeOptions
            if let minimumFreeBytes { options.minimumFreeBytes = minimumFreeBytes }
            options.now = environment.now
            // The Steam folders this run looks at are guarded for the store as well.
            options.steamGate = writeGate()
            return try LibraryStore(root: libraryRoot, options: options)
        }

        func bridge(quietSeconds: Double?, depotQuietSeconds: Double? = nil) -> SteamBridge {
            var policy = environment.bridgePolicy
            if let quietSeconds {
                policy.quietSeconds = quietSeconds
                policy.longQuietSeconds = max(policy.longQuietSeconds, quietSeconds)
                policy.depotQuietSeconds = max(policy.depotQuietSeconds, quietSeconds)
            }
            if let depotQuietSeconds { policy.depotQuietSeconds = depotQuietSeconds }
            return SteamBridge(steamRoot: steamRoot, policy: policy, now: environment.now)
        }

        /// The bridge with `--quiet-seconds` and `--depot-quiet-seconds` from the arguments.
        func bridge(_ arguments: Arguments) throws -> SteamBridge {
            bridge(quietSeconds: try arguments.double("--quiet-seconds", range: 0...86_400),
                   depotQuietSeconds: try arguments.double("--depot-quiet-seconds", range: 0...604_800))
        }
    }

    static func folderURL(_ path: String) -> URL {
        URL(fileURLWithPath: (path as NSString).expandingTildeInPath).standardizedFileURL
    }

    static func exitCode(for error: LibraryError) -> Int32 {
        switch error {
        case .notFound: return exitNotFound
        case .insufficientSpace: return exitNoSpace
        case .network: return exitNetwork
        case .steamAccessDenied: return exitSteamDenied
        case .busy: return exitBusy
        default: return exitFailure
        }
    }

    /// Runs one command line (without the program name) and returns what it printed.
    public static func run(_ arguments: [String], environment: Environment = Environment()) async -> Result {
        // The options that every command takes can stand anywhere on the line.
        var rest: [String] = []
        var json = false
        var libraryRoot = environment.libraryRoot
        var steamRoot = environment.steamRoot
        var minimumFreeBytes: Int64?
        var index = 0
        var earlyError: String?
        while index < arguments.count {
            let argument = arguments[index]
            index += 1
            switch argument {
            case "--json":
                json = true
            case "--library", "--steam-root", "--min-free-gib":
                guard index < arguments.count else {
                    earlyError = "\(argument) needs a value"
                    break
                }
                let value = arguments[index]
                index += 1
                if argument == "--library" {
                    libraryRoot = folderURL(value)
                } else if argument == "--steam-root" {
                    steamRoot = folderURL(value)
                } else if let number = Double(value), number.isFinite, number >= 0, number <= 1_000_000 {
                    minimumFreeBytes = Int64(number * Double(ByteCount.gibibyte))
                } else {
                    earlyError = "--min-free-gib needs a number of gibibytes"
                }
            default:
                rest.append(argument)
            }
        }
        let output = Output(json: json, live: environment.liveOutput)
        var errorOutput = ""
        if let earlyError {
            return Result(exitCode: exitUsage, output: "", errorOutput: terminalSafe("driftglass-library: \(earlyError)\n\n\(usage)"))
        }
        let context = Context(environment: environment, output: output, libraryRoot: libraryRoot, steamRoot: steamRoot, minimumFreeBytes: minimumFreeBytes)
        do {
            try await dispatch(rest, context)
        } catch let error as UsageError {
            output.exitCode = exitUsage
            errorOutput = "driftglass-library: \(oneLine(error.message))\n\n\(usage)"
        } catch let error as LibraryError {
            output.exitCode = exitCode(for: error)
            errorOutput = "driftglass-library: error: \(oneLine(error.description))\n"
        } catch let error as WorkshopCatalogError {
            output.exitCode = exitCode(for: error)
            errorOutput = "driftglass-library: error: \(oneLine(error.description))\n"
        } catch {
            output.exitCode = exitFailure
            errorOutput = "driftglass-library: error: \(oneLine(String(describing: error)))\n"
        }
        return Result(exitCode: output.exitCode, output: output.text, errorOutput: terminalSafe(errorOutput))
    }

    static func dispatch(_ arguments: [String], _ context: Context) async throws {
        guard let command = arguments.first else { throw UsageError(message: "no command given") }
        let rest = Array(arguments.dropFirst())
        switch command {
        case "help", "--help", "-h":
            context.output.line()
            for line in usage.split(separator: "\n", omittingEmptySubsequences: false) { context.output.line(String(line)) }
        case "version", "--version":
            // The version of LibraryKit's programs ("1.0.0-r2" in a round build). No library is opened.
            context.output.line("driftglass-library \(LibraryBuild.text)")
        case "status": try status(rest, context)
        case "list": try list(rest, context, search: false)
        case "search": try list(rest, context, search: true)
        case "info": try info(rest, context)
        case "tags": try tags(rest, context)
        case "import": try importFolders(rest, context)
        case "remove": try remove(rest, context)
        case "rescan": try rescan(rest, context)
        case "verify": try verify(rest, context)
        case "favourites", "favorites": try favourites(rest, context)
        case "collections": try collections(rest, context)
        case "history": try history(rest, context)
        case "settings": try settings(rest, context)
        case "playlists": try playlists(rest, context)
        case "filters": try filters(rest, context)
        case "steam": try await steam(rest, context)
        case "subscriptions": try subscriptions(rest, context)
        case "downloads": try downloads(rest, context)
        case "wanted": try await wanted(rest, context)
        case "metadata": try await metadata(rest, context)
        case "workshop": try await workshop(rest, context)
        case "windows": try windows(rest, context)
        case "explore": try await explore(rest, context)
        case "related": try await related(rest, context)
        case "updates": try await updates(rest, context)
        case "profiles": try profiles(rest, context)
        default:
            throw UsageError(message: "unknown command \(command)")
        }
    }

    // MARK: Small helpers for text output

    static func pad(_ text: String, _ width: Int) -> String {
        text.count >= width ? text : text + String(repeating: " ", count: width - text.count)
    }

    static func date(_ seconds: Int64?) -> String {
        guard let seconds else { return "-" }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone.current
        return formatter.string(from: Date(timeIntervalSince1970: TimeInterval(seconds)))
    }

    static func itemLine(_ item: LibraryItem) -> String {
        let mark = item.isFavourite ? "*" : " "
        let state = item.filesPresent ? pad(ByteCount.text(item.sizeBytes), 10) : pad("missing", 10)
        let title = item.title.isEmpty ? "(no title)" : item.title
        return "\(pad(item.key, 12)) \(mark) \(pad(item.kind, 11)) \(state) \(title)"
    }
}
