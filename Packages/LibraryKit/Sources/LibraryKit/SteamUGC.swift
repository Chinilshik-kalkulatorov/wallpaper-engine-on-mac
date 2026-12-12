import Darwin
import Foundation
import Security

// One-click «Подписаться» / «Отписаться» (1.1.0 contract, rule 1): `driftglass-steamugc` loads the
// Steam client's own `libsteam_api.dylib` at run time, runs as app 431960 through his signed-in
// client, calls `ISteamUGC::SubscribeItem` / `UnsubscribeItem` or read-only queries, and ends.
//
// Nothing of Valve's SDK is in this repository: the dozen flat-API functions are declared here as
// C function types written from the public `steam_api_flat.h` names (the dylib's own export table
// carries them). No password, cookie, token or Steam config file is read; no account data is logged
// or stored.
//
// The order inside one run:
//   1. a `steam_osx` process must run (the helper never starts Steam and never calls
//      `SteamAPI_RestartAppIfNecessary`), else `steam-not-running`;
//   2. the library is one fixed regular file in the client's bundle, no link followed, else
//      `library-missing` / `library-untrusted`;
//   3. its signature must satisfy Valve's Developer ID requirement (library validation is switched
//      off for this one helper, so the helper checks the signature itself), else `library-untrusted`;
//   4. `SteamAppId` and `SteamGameId` = 431960 in the helper's own environment, `dlopen`, `dlsym` of
//      the exact names below, else `interface-missing`;
//   5. `SteamAPI_InitFlat`, else `init-failed` with Steam's message;
//   6. the command; then `SteamAPI_Shutdown` exactly once.
// The real library is loaded only by the installed helper
// (`/Applications/<name>.app/Contents/Helpers/driftglass-steamugc`) or with
// `DRIFTGLASS_STEAMUGC_ALLOW_REAL=1`; tests use `SteamUGCLibrary` fakes and never the real file.

/// The bits of `ISteamUGC::GetItemState` (EItemState).
public struct SteamUGCItemState: Codable, Sendable, Equatable {
    public var subscribed: Bool
    public var legacy: Bool
    public var installed: Bool
    public var needsUpdate: Bool
    public var downloading: Bool
    public var pending: Bool
    public var raw: Int

    public init(raw: UInt32) {
        subscribed = raw & 1 != 0
        legacy = raw & 2 != 0
        installed = raw & 4 != 0
        needsUpdate = raw & 8 != 0
        downloading = raw & 16 != 0
        pending = raw & 32 != 0
        self.raw = Int(raw)
    }

    /// Installed, and the client neither downloads nor waits to download it.
    public var isSettled: Bool { installed && !downloading && !pending }
}

/// One line of `driftglass-steamugc`'s output. It is also the error of a run that cannot go on.
public struct SteamUGCResult: Codable, Sendable, Equatable, Error {
    public enum Outcome: String, Codable, Sendable, CaseIterable {
        case ok
        case failed
        case steamNotRunning = "steam-not-running"
        case libraryMissing = "library-missing"
        case libraryUntrusted = "library-untrusted"
        case interfaceMissing = "interface-missing"
        case initFailed = "init-failed"
        case timeout
        case notAllowed = "not-allowed"
    }

    public var result: Outcome
    /// Steam's EResult of a subscribe or unsubscribe (1 ok, 15 Access Denied, …).
    public var eresult: Int?
    public var id: String?
    public var state: SteamUGCItemState?
    public var bytesDownloaded: Int64?
    public var bytesTotal: Int64?
    /// `count` / `subscribed` without ids: how many items the account subscribes to.
    public var count: Int?
    /// How long `SteamAPI_InitFlat` took.
    public var initMs: Int?
    public var detail: String?

    public init(result: Outcome, eresult: Int? = nil, id: String? = nil, state: SteamUGCItemState? = nil, bytesDownloaded: Int64? = nil,
                bytesTotal: Int64? = nil, count: Int? = nil, initMs: Int? = nil, detail: String? = nil) {
        self.result = result
        self.eresult = eresult
        self.id = id
        self.state = state
        self.bytesDownloaded = bytesDownloaded
        self.bytesTotal = bytesTotal
        self.count = count
        self.initMs = initMs
        self.detail = detail
    }

    private enum CodingKeys: String, CodingKey { case result, eresult, id, state, bytesDownloaded, bytesTotal, count, initMs, detail }

    /// Every name is written, a missing value as null.
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(result, forKey: .result)
        try container.encode(eresult, forKey: .eresult)
        try container.encode(id, forKey: .id)
        try container.encode(state, forKey: .state)
        try container.encode(bytesDownloaded, forKey: .bytesDownloaded)
        try container.encode(bytesTotal, forKey: .bytesTotal)
        try container.encode(count, forKey: .count)
        try container.encode(initMs, forKey: .initMs)
        try container.encode(detail, forKey: .detail)
    }

    /// One line of JSON, keys sorted.
    public var json: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? "{\"result\":\"failed\"}"
    }

    /// 0 ok; 3 steam-not-running; 4 library-missing, library-untrusted or interface-missing;
    /// 5 init-failed; 6 timeout; 1 otherwise.
    public var exitCode: Int32 {
        switch result {
        case .ok: return 0
        case .steamNotRunning: return 3
        case .libraryMissing, .libraryUntrusted, .interfaceMissing: return 4
        case .initFailed: return 5
        case .timeout: return 6
        case .failed, .notAllowed: return 1
        }
    }

    /// The one-click way cannot be used now: «Подписаться» opens the item's page in Steam
    /// instead (1.0.0's way), and the tile says why (`russianText`).
    public var fallsBackToSteamPage: Bool {
        switch result {
        case .steamNotRunning, .libraryMissing, .libraryUntrusted, .interfaceMissing, .initFailed, .notAllowed: return true
        case .ok, .failed, .timeout: return false
        }
    }

    /// The words for the window.
    public var russianText: String {
        switch result {
        case .ok: return "Готово"
        case .failed:
            if eresult == 15 { return "Steam отказал в доступе к этому файлу" }
            if let eresult { return "Steam не выполнил запрос (код \(eresult))" }
            return "Steam не выполнил запрос"
        case .steamNotRunning: return "Steam не запущен"
        case .libraryMissing: return "В Steam не найдена библиотека Steamworks"
        case .libraryUntrusted: return "Библиотека Steamworks в Steam не подписана Valve"
        case .interfaceMissing: return "Эта версия Steam не поддерживает подписку из программы"
        case .initFailed: return "Steam не принял подключение программы"
        case .timeout: return "Steam не ответил вовремя"
        case .notAllowed: return "Подписка из программы доступна только в установленной программе"
        }
    }
}

/// The calls the helper makes, behind a protocol so that tests run the whole session with a fake.
/// `DylibSteamUGC` is the real one.
public protocol SteamUGCLibrary: AnyObject {
    /// `SteamAPI_InitFlat`: 0 OK, 1 failed, 2 no Steam client, 3 version mismatch; and Steam's message.
    func initialise() -> (Int32, String)
    /// After a successful `initialise`: whether `SteamUGC_v021` and `SteamUtils_v011` gave interfaces.
    var interfacesPresent: Bool { get }
    /// `SubscribeItem`: a `SteamAPICall_t`, 0 when the call could not be made.
    func subscribe(_ id: UInt64) -> UInt64
    func unsubscribe(_ id: UInt64) -> UInt64
    /// `IsAPICallCompleted`.
    func callCompleted(_ call: UInt64) -> (done: Bool, ioFailed: Bool)
    /// `GetAPICallResult` into a buffer of `SteamUGC.callResultSize` bytes; nil when it fails.
    func callResult(_ call: UInt64, expected: Int32) -> [UInt8]?
    /// `GetAPICallFailureReason`.
    func callFailureReason(_ call: UInt64) -> Int32
    /// `GetNumSubscribedItems(false)`.
    func numSubscribed() -> UInt32
    func itemState(_ id: UInt64) -> UInt32
    /// `GetItemDownloadInfo`: (downloaded, total), nil when the client has no download for it.
    func downloadInfo(_ id: UInt64) -> (UInt64, UInt64)?
    func runCallbacks()
    func shutdown()
}

public enum SteamUGC {
    /// Where the client keeps the library, relative to its Steam root.
    public static let libraryRelativePath = "Steam.AppBundle/Steam/Contents/MacOS/Frameworks/Steam Helper.app/Contents/MacOS/libsteam_api.dylib"
    /// Valve's Developer ID (Team MXGJJ98X76), as the 1.1.0 research checked it with codesign.
    public static let valveRequirement = "anchor apple generic and certificate leaf[subject.OU] = \"MXGJJ98X76\""
    public static let allowRealVariable = "DRIFTGLASS_STEAMUGC_ALLOW_REAL"
    public static let helperName = "driftglass-steamugc"

    /// `RemoteStorageSubscribePublishedFileResult_t` (k_iSteamRemoteStorageCallbacks 1300 + 13).
    public static let subscribeCallback: Int32 = 1313
    /// `RemoteStorageUnsubscribePublishedFileResult_t` (1300 + 15).
    public static let unsubscribeCallback: Int32 = 1315
    /// Both results: Int32 eResult at 0 and UInt64 publishedFileId at 4 under the 4-byte callback
    /// packing of macOS; 12 bytes.
    public static let callResultSize = 12

    /// The exact exported names the helper looks up; one missing gives `interface-missing`.
    public static let symbolNames = [
        "SteamAPI_InitFlat",
        "SteamAPI_Shutdown",
        "SteamAPI_RunCallbacks",
        "SteamAPI_SteamUGC_v021",
        "SteamAPI_SteamUtils_v011",
        "SteamAPI_ISteamUGC_SubscribeItem",
        "SteamAPI_ISteamUGC_UnsubscribeItem",
        "SteamAPI_ISteamUGC_GetNumSubscribedItems",
        "SteamAPI_ISteamUGC_GetItemState",
        "SteamAPI_ISteamUGC_GetItemDownloadInfo",
        "SteamAPI_ISteamUtils_IsAPICallCompleted",
        "SteamAPI_ISteamUtils_GetAPICallResult",
        "SteamAPI_ISteamUtils_GetAPICallFailureReason",
    ]

    public static func libraryPath(steamRoot: URL = SteamGate.defaultSteamRoot) -> String {
        steamRoot.appendingPathComponent(libraryRelativePath).path
    }

    /// A Workshop id as the helper takes it: 1 to 20 digits, not 0, within 64 bits.
    public static func parseID(_ text: String) -> UInt64? {
        guard !text.isEmpty, text.utf8.count <= 20, text.utf8.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 }), let value = UInt64(text), value > 0 else { return nil }
        return value
    }

    /// The subscribe or unsubscribe result: (eResult, publishedFileId), nil for a buffer of another size.
    public static func parseCallResult(_ bytes: [UInt8]) -> (eresult: Int32, id: UInt64)? {
        guard bytes.count == callResultSize else { return nil }
        return bytes.withUnsafeBytes { raw in
            (Int32(littleEndian: raw.loadUnaligned(fromByteOffset: 0, as: Int32.self)),
             UInt64(littleEndian: raw.loadUnaligned(fromByteOffset: 4, as: UInt64.self)))
        }
    }

    /// Checks a file's code signature against a requirement with Security's static code check
    /// (`SecStaticCodeCreateWithPath`, `SecStaticCodeCheckValidity`). Nil when it is satisfied;
    /// otherwise why not.
    public static func signatureProblem(path: String, requirement: String) -> String? {
        var code: SecStaticCode?
        let created = SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code)
        guard created == errSecSuccess, let code else { return "no code signature could be read (\(describe(created)))" }
        var compiled: SecRequirement?
        let parsed = SecRequirementCreateWithString(requirement as CFString, [], &compiled)
        guard parsed == errSecSuccess, let compiled else { return "the requirement does not compile (\(describe(parsed)))" }
        let checked = SecStaticCodeCheckValidity(code, [], compiled)
        return checked == errSecSuccess ? nil : "the signature does not satisfy \(requirement) (\(describe(checked)))"
    }

    private static func describe(_ status: OSStatus) -> String {
        let text = SecCopyErrorMessageString(status, nil).map { $0 as String } ?? ""
        return text.isEmpty ? "OSStatus \(status)" : "OSStatus \(status): \(text)"
    }
}

// MARK: The real library

/// `libsteam_api.dylib` of the Steam client, loaded with `dlopen` and called through the flat API.
public final class DylibSteamUGC: SteamUGCLibrary {
    typealias InitFlat = @convention(c) (UnsafeMutablePointer<CChar>?) -> Int32
    typealias Plain = @convention(c) () -> Void
    typealias Accessor = @convention(c) () -> OpaquePointer?
    typealias ItemCall = @convention(c) (OpaquePointer?, UInt64) -> UInt64
    typealias NumSubscribed = @convention(c) (OpaquePointer?, Bool) -> UInt32
    typealias ItemState = @convention(c) (OpaquePointer?, UInt64) -> UInt32
    typealias DownloadInfo = @convention(c) (OpaquePointer?, UInt64, UnsafeMutablePointer<UInt64>?, UnsafeMutablePointer<UInt64>?) -> Bool
    typealias IsCompleted = @convention(c) (OpaquePointer?, UInt64, UnsafeMutablePointer<Bool>?) -> Bool
    typealias CallResult = @convention(c) (OpaquePointer?, UInt64, UnsafeMutableRawPointer?, Int32, Int32, UnsafeMutablePointer<Bool>?) -> Bool
    typealias FailureReason = @convention(c) (OpaquePointer?, UInt64) -> Int32

    private let initFlat: InitFlat
    private let shutdownCall: Plain
    private let runCallbacksCall: Plain
    private let ugcAccessor: Accessor
    private let utilsAccessor: Accessor
    private let subscribeCall: ItemCall
    private let unsubscribeCall: ItemCall
    private let numSubscribedCall: NumSubscribed
    private let itemStateCall: ItemState
    private let downloadInfoCall: DownloadInfo
    private let isCompletedCall: IsCompleted
    private let callResultCall: CallResult
    private let failureReasonCall: FailureReason
    private var ugc: OpaquePointer?
    private var utils: OpaquePointer?

    /// Resolves every name of `SteamUGC.symbolNames` through `lookup`; nil with the first missing
    /// name when one is not there.
    init(lookup: (String) -> UnsafeMutableRawPointer?) throws {
        var resolved: [String: UnsafeMutableRawPointer] = [:]
        for name in SteamUGC.symbolNames {
            guard let pointer = lookup(name) else { throw Missing(name: name) }
            resolved[name] = pointer
        }
        func function<T>(_ name: String, _ type: T.Type) -> T { unsafeBitCast(resolved[name]!, to: type) }
        initFlat = function("SteamAPI_InitFlat", InitFlat.self)
        shutdownCall = function("SteamAPI_Shutdown", Plain.self)
        runCallbacksCall = function("SteamAPI_RunCallbacks", Plain.self)
        ugcAccessor = function("SteamAPI_SteamUGC_v021", Accessor.self)
        utilsAccessor = function("SteamAPI_SteamUtils_v011", Accessor.self)
        subscribeCall = function("SteamAPI_ISteamUGC_SubscribeItem", ItemCall.self)
        unsubscribeCall = function("SteamAPI_ISteamUGC_UnsubscribeItem", ItemCall.self)
        numSubscribedCall = function("SteamAPI_ISteamUGC_GetNumSubscribedItems", NumSubscribed.self)
        itemStateCall = function("SteamAPI_ISteamUGC_GetItemState", ItemState.self)
        downloadInfoCall = function("SteamAPI_ISteamUGC_GetItemDownloadInfo", DownloadInfo.self)
        isCompletedCall = function("SteamAPI_ISteamUtils_IsAPICallCompleted", IsCompleted.self)
        callResultCall = function("SteamAPI_ISteamUtils_GetAPICallResult", CallResult.self)
        failureReasonCall = function("SteamAPI_ISteamUtils_GetAPICallFailureReason", FailureReason.self)
    }

    struct Missing: Error {
        let name: String
    }

    public func initialise() -> (Int32, String) {
        // SteamErrMsg is char[1024].
        var message = [CChar](repeating: 0, count: 1024)
        let result = message.withUnsafeMutableBufferPointer { initFlat($0.baseAddress) }
        let text = String(decoding: message.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        if result == 0 {
            ugc = ugcAccessor()
            utils = utilsAccessor()
        }
        return (result, text)
    }

    public var interfacesPresent: Bool { ugc != nil && utils != nil }

    public func subscribe(_ id: UInt64) -> UInt64 { subscribeCall(ugc, id) }
    public func unsubscribe(_ id: UInt64) -> UInt64 { unsubscribeCall(ugc, id) }

    public func callCompleted(_ call: UInt64) -> (done: Bool, ioFailed: Bool) {
        var failed = false
        let done = isCompletedCall(utils, call, &failed)
        return (done, failed)
    }

    public func callResult(_ call: UInt64, expected: Int32) -> [UInt8]? {
        var buffer = [UInt8](repeating: 0, count: SteamUGC.callResultSize)
        var failed = false
        let ok = buffer.withUnsafeMutableBytes { raw in
            callResultCall(utils, call, raw.baseAddress, Int32(SteamUGC.callResultSize), expected, &failed)
        }
        return ok && !failed ? buffer : nil
    }

    public func callFailureReason(_ call: UInt64) -> Int32 { failureReasonCall(utils, call) }
    public func numSubscribed() -> UInt32 { numSubscribedCall(ugc, false) }
    public func itemState(_ id: UInt64) -> UInt32 { itemStateCall(ugc, id) }

    public func downloadInfo(_ id: UInt64) -> (UInt64, UInt64)? {
        var downloaded: UInt64 = 0
        var total: UInt64 = 0
        return downloadInfoCall(ugc, id, &downloaded, &total) ? (downloaded, total) : nil
    }

    public func runCallbacks() { runCallbacksCall() }
    public func shutdown() { shutdownCall() }
}

/// Finds, checks and opens the library (steps 2 to 4 of the order at the head of this file). Every
/// step is replaceable for tests, which never open the real file.
public struct SteamUGCLoader {
    public var path: String
    public var requirement = SteamUGC.valveRequirement
    /// Nil when the file at the path satisfies the requirement; otherwise why not.
    public var checkSignature: (String, String) -> String? = { SteamUGC.signatureProblem(path: $0, requirement: $1) }
    /// Why `open` failed.
    public struct OpenFailure: Error, Equatable, ExpressibleByStringLiteral {
        public var reason: String
        public init(reason: String) { self.reason = reason }
        public init(stringLiteral value: String) { reason = value }
    }

    /// `dlopen(path, RTLD_NOW | RTLD_LOCAL)`; the handle, or why it failed.
    public var open: (String) -> Result<UnsafeMutableRawPointer, OpenFailure> = { path in
        if let handle = dlopen(path, RTLD_NOW | RTLD_LOCAL) { return .success(handle) }
        return .failure(OpenFailure(reason: dlerror().map { String(cString: $0) } ?? "dlopen failed"))
    }
    public var lookup: (UnsafeMutableRawPointer, String) -> UnsafeMutableRawPointer? = { handle, name in dlsym(handle, name) }
    /// Sets a variable in the helper's own environment (`setenv`).
    public var setVariable: (String, String) -> Void = { name, value in setenv(name, value, 1) }

    public init(path: String) {
        self.path = path
    }

    /// The device and inode of a regular file at `path`, no link followed; or the problem.
    static func identity(_ path: String) -> Result<(dev_t, ino_t), SteamUGCResult> {
        var info = stat()
        guard lstat(path, &info) == 0 else {
            if errno == ENOENT || errno == ENOTDIR {
                return .failure(SteamUGCResult(result: .libraryMissing, detail: "the Steam client has no libsteam_api.dylib at \(path)"))
            }
            return .failure(SteamUGCResult(result: .libraryMissing, detail: "libsteam_api.dylib cannot be looked at (errno \(errno))"))
        }
        guard (info.st_mode & S_IFMT) == S_IFREG else {
            let what = (info.st_mode & S_IFMT) == S_IFLNK ? "a symbolic link" : "not a regular file"
            return .failure(SteamUGCResult(result: .libraryUntrusted, detail: "libsteam_api.dylib is \(what); it is not loaded"))
        }
        return .success((info.st_dev, info.st_ino))
    }

    /// The library ready for `initialise`, or the result that says why not.
    public func load() -> Result<any SteamUGCLibrary, SteamUGCResult> {
        let before: (dev_t, ino_t)
        switch SteamUGCLoader.identity(path) {
        case .failure(let result): return .failure(result)
        case .success(let identity): before = identity
        }
        if let problem = checkSignature(path, requirement) {
            return .failure(SteamUGCResult(result: .libraryUntrusted, detail: "libsteam_api.dylib is not Valve's: \(problem)"))
        }
        // The file that was checked must still be the file that is opened.
        guard case .success(let checked) = SteamUGCLoader.identity(path), checked == before else {
            return .failure(SteamUGCResult(result: .libraryUntrusted, detail: "libsteam_api.dylib changed while it was checked; it is not loaded"))
        }
        setVariable("SteamAppId", SteamGate.appID)
        setVariable("SteamGameId", SteamGate.appID)
        let handle: UnsafeMutableRawPointer
        switch open(path) {
        case .failure(let failure): return .failure(SteamUGCResult(result: .libraryMissing, detail: "libsteam_api.dylib could not be loaded: \(failure.reason)"))
        case .success(let opened): handle = opened
        }
        guard case .success(let opened) = SteamUGCLoader.identity(path), opened == before else {
            return .failure(SteamUGCResult(result: .libraryUntrusted, detail: "libsteam_api.dylib changed while it was loaded"))
        }
        do {
            return .success(try DylibSteamUGC(lookup: { lookup(handle, $0) }))
        } catch let missing as DylibSteamUGC.Missing {
            return .failure(SteamUGCResult(result: .interfaceMissing, detail: "libsteam_api.dylib has no \(missing.name)"))
        } catch {
            return .failure(SteamUGCResult(result: .interfaceMissing, detail: "\(error)"))
        }
    }
}

// MARK: One session

/// What one run of the helper does once the library is there (steps 5 and 6).
public struct SteamUGCSession {
    public enum Command: Equatable, Sendable {
        case subscribe([UInt64])
        case unsubscribe([UInt64])
        case state([UInt64])
        case count
    }

    public struct Timing: Sendable {
        /// Between two looks at a call in flight.
        public var pollSeconds: Double = 0.05
        /// A subscribe or unsubscribe that has not completed by then is `timeout`.
        public var callLimitSeconds: Double = 20
        /// Between two lines of `--follow`.
        public var followSeconds: Double = 0.5
        /// `--follow` ends after this long at the latest.
        public var followLimitSeconds: Double = 30 * 60

        public init() {}
    }

    public var timing = Timing()
    public var sleep: (Double) -> Void = { seconds in
        guard seconds > 0 else { return }
        usleep(useconds_t(min(seconds, 60) * 1_000_000))
    }
    public var now: () -> Date = { Date() }
    /// False once standard input is closed (the caller stops following).
    public var inputIsOpen: () -> Bool = SteamUGCSession.standardInputIsOpen

    public init() {}

    /// False when standard input has reached its end or was hung up; true while it is open (also
    /// when it is a terminal nobody types into).
    public static func standardInputIsOpen() -> Bool {
        var descriptor = pollfd(fd: 0, events: Int16(POLLIN), revents: 0)
        let ready = poll(&descriptor, 1, 0)
        guard ready > 0 else { return ready == 0 }
        if descriptor.revents & Int16(POLLNVAL) != 0 { return false }
        if descriptor.revents & Int16(POLLIN) != 0 {
            var buffer = [UInt8](repeating: 0, count: 256)
            let count = read(0, &buffer, buffer.count)
            return count > 0
        }
        return descriptor.revents & Int16(POLLHUP) == 0
    }

    /// Runs one command and returns the exit code; `emit` gets every line. `SteamAPI_Shutdown` runs
    /// exactly once on every path after a successful `SteamAPI_InitFlat`, and never after a failed one.
    public func run(_ command: Command, follow: UInt64?, library: any SteamUGCLibrary, emit: (SteamUGCResult) -> Void) -> Int32 {
        let started = now()
        let (code, message) = library.initialise()
        let initMs = Int((now().timeIntervalSince(started) * 1000).rounded())
        guard code == 0 else {
            let meaning = [1: "failed", 2: "no Steam client is running", 3: "the Steam client is of another version"][Int(code)] ?? "result \(code)"
            let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
            let result = SteamUGCResult(result: .initFailed, initMs: initMs, detail: "SteamAPI_InitFlat: \(meaning)" + (text.isEmpty ? "" : " (\(text))"))
            emit(result)
            return result.exitCode
        }
        defer { library.shutdown() }
        guard library.interfacesPresent else {
            let result = SteamUGCResult(result: .interfaceMissing, initMs: initMs, detail: "SteamUGC_v021 or SteamUtils_v011 gave no interface")
            emit(result)
            return result.exitCode
        }
        var exitCode: Int32 = 0
        func report(_ result: SteamUGCResult) {
            emit(result)
            if exitCode == 0 { exitCode = result.exitCode }
        }
        switch command {
        case .count:
            report(SteamUGCResult(result: .ok, count: Int(library.numSubscribed()), initMs: initMs))
        case .state(let ids):
            for id in ids { report(itemReport(id, library: library, initMs: initMs)) }
        case .subscribe(let ids):
            for id in ids { report(change(id, subscribe: true, library: library, initMs: initMs)) }
        case .unsubscribe(let ids):
            for id in ids { report(change(id, subscribe: false, library: library, initMs: initMs)) }
        }
        // A follow only after every line of the command was ok: after a refused subscribe the
        // file never arrives, and following would keep the Steam session (Wallpaper Engine shown
        // as running) open until the follow limit.
        if let follow, exitCode == 0 { exitCode = self.follow(follow, library: library, initMs: initMs, emit: emit) }
        return exitCode
    }

    private func itemReport(_ id: UInt64, library: any SteamUGCLibrary, initMs: Int, base: SteamUGCResult? = nil) -> SteamUGCResult {
        var result = base ?? SteamUGCResult(result: .ok)
        result.id = String(id)
        result.initMs = initMs
        result.state = SteamUGCItemState(raw: library.itemState(id))
        if let (downloaded, total) = library.downloadInfo(id) {
            result.bytesDownloaded = Int64(clamping: downloaded)
            result.bytesTotal = Int64(clamping: total)
        }
        return result
    }

    private func change(_ id: UInt64, subscribe: Bool, library: any SteamUGCLibrary, initMs: Int) -> SteamUGCResult {
        let name = subscribe ? "SubscribeItem" : "UnsubscribeItem"
        let call = subscribe ? library.subscribe(id) : library.unsubscribe(id)
        guard call != 0 else {
            return itemReport(id, library: library, initMs: initMs, base: SteamUGCResult(result: .failed, detail: "\(name) could not be called"))
        }
        let deadline = now().addingTimeInterval(timing.callLimitSeconds)
        while true {
            library.runCallbacks()
            let (done, ioFailed) = library.callCompleted(call)
            if done {
                if ioFailed {
                    let reason = library.callFailureReason(call)
                    return itemReport(id, library: library, initMs: initMs,
                                      base: SteamUGCResult(result: .failed, detail: "\(name) failed in the client (ESteamAPICallFailure \(reason))"))
                }
                let expected = subscribe ? SteamUGC.subscribeCallback : SteamUGC.unsubscribeCallback
                guard let bytes = library.callResult(call, expected: expected) else {
                    let reason = library.callFailureReason(call)
                    return itemReport(id, library: library, initMs: initMs,
                                      base: SteamUGCResult(result: .failed, detail: "the result of \(name) could not be read (ESteamAPICallFailure \(reason))"))
                }
                guard let (eresult, answeredID) = SteamUGC.parseCallResult(bytes) else {
                    return itemReport(id, library: library, initMs: initMs,
                                      base: SteamUGCResult(result: .failed, detail: "the result of \(name) has \(bytes.count) bytes, not \(SteamUGC.callResultSize)"))
                }
                guard eresult == 1 else {
                    return itemReport(id, library: library, initMs: initMs, base: SteamUGCResult(result: .failed, eresult: Int(eresult), detail: "\(name): EResult \(eresult)"))
                }
                guard answeredID == id else {
                    return itemReport(id, library: library, initMs: initMs,
                                      base: SteamUGCResult(result: .failed, eresult: Int(eresult), detail: "\(name) answered for another file"))
                }
                return itemReport(id, library: library, initMs: initMs, base: SteamUGCResult(result: .ok, eresult: 1))
            }
            guard now() < deadline else {
                return itemReport(id, library: library, initMs: initMs,
                                  base: SteamUGCResult(result: .timeout, detail: "\(name) did not complete within \(Int(timing.callLimitSeconds)) s"))
            }
            sleep(timing.pollSeconds)
        }
    }

    /// One line every `followSeconds` with the item's state and bytes, until it is installed with
    /// neither a download nor a pending one (exit 0), standard input closes (the caller stopped
    /// following; exit 0, no further line), or `followLimitSeconds` pass: then a last `timeout`
    /// line with the state as it is, and exit 6.
    private func follow(_ id: UInt64, library: any SteamUGCLibrary, initMs: Int, emit: (SteamUGCResult) -> Void) -> Int32 {
        let deadline = now().addingTimeInterval(timing.followLimitSeconds)
        while inputIsOpen() {
            guard now() < deadline else {
                library.runCallbacks()
                let line = itemReport(id, library: library, initMs: initMs,
                                      base: SteamUGCResult(result: .timeout, detail: "the client had not finished the file within \(Int(timing.followLimitSeconds)) s"))
                emit(line)
                return line.exitCode
            }
            sleep(timing.followSeconds)
            library.runCallbacks()
            let line = itemReport(id, library: library, initMs: initMs)
            emit(line)
            if line.state?.isSettled == true { return 0 }
        }
        return 0
    }
}

// MARK: The command line

/// `driftglass-steamugc subscribe|unsubscribe|state <id>… [--follow <id>] --json`,
/// `driftglass-steamugc count|subscribed [--json]` (and `subscribed <id>…`, which is `state`),
/// `driftglass-steamugc --version`. Kept here so that tests run it in-process.
public enum SteamUGCCommand {
    public struct Environment {
        public var variables: [String: String]
        /// The path of the running executable, links resolved.
        public var executablePath: String
        /// The library the real helper loads.
        public var realLibraryPath = SteamUGC.libraryPath()
        /// The library this run loads (tests name a stand-in; the command line cannot change it).
        public var libraryPath = SteamUGC.libraryPath()
        /// The names of the running processes; nil when the table cannot be read.
        public var processNames: () -> [String]? = { ProcessList.readNames() }
        /// Replaces the loader (tests): the library for a path, or why there is none.
        public var makeLibrary: ((String) -> Result<any SteamUGCLibrary, SteamUGCResult>)?
        public var session = SteamUGCSession()

        public init(variables: [String: String], executablePath: String) {
            self.variables = variables
            self.executablePath = executablePath
        }

        public static func process() -> Environment {
            let path = Bundle.main.executableURL?.resolvingSymlinksInPath().path ?? CommandLine.arguments.first ?? ""
            return Environment(variables: ProcessInfo.processInfo.environment, executablePath: path)
        }
    }

    public static let usage = "usage: driftglass-steamugc subscribe|unsubscribe|state <id>... [--follow <id>] --json | count|subscribed [--json]"

    /// Runs one command line (without the program name); `emit` gets every output line. Returns the exit code.
    public static func run(_ arguments: [String], environment: Environment, emit: (String) -> Void) -> Int32 {
        if arguments == ["--version"] {
            emit("\(SteamUGC.helperName) \(LibraryBuild.text)")
            return 0
        }
        func refuse(_ result: SteamUGCResult) -> Int32 {
            emit(result.json)
            return result.exitCode
        }
        var action: String?
        var ids: [UInt64] = []
        var follow: UInt64?
        var index = 0
        while index < arguments.count {
            let argument = arguments[index]
            index += 1
            switch argument {
            case "--json":
                continue
            case "--follow":
                guard index < arguments.count, let id = SteamUGC.parseID(arguments[index]) else {
                    return refuse(SteamUGCResult(result: .failed, detail: "\(usage); --follow needs a Workshop id"))
                }
                follow = id
                index += 1
            case "subscribe", "unsubscribe", "state", "count", "subscribed":
                guard action == nil else { return refuse(SteamUGCResult(result: .failed, detail: "\(usage); one command only")) }
                action = argument
            default:
                guard action != nil, let id = SteamUGC.parseID(argument) else {
                    return refuse(SteamUGCResult(result: .failed, detail: "\(usage); not understood: \(argument)"))
                }
                if !ids.contains(id) { ids.append(id) }
            }
        }
        let command: SteamUGCSession.Command
        switch action {
        case "subscribe"?, "unsubscribe"?, "state"?:
            guard !ids.isEmpty else { return refuse(SteamUGCResult(result: .failed, detail: "\(usage); \(action!) needs at least one Workshop id")) }
            command = action == "subscribe" ? .subscribe(ids) : action == "unsubscribe" ? .unsubscribe(ids) : .state(ids)
        case "subscribed"?:
            command = ids.isEmpty ? .count : .state(ids)
        case "count"?:
            guard ids.isEmpty else { return refuse(SteamUGCResult(result: .failed, detail: "\(usage); count takes no id")) }
            command = .count
        default:
            return refuse(SteamUGCResult(result: .failed, detail: usage))
        }

        // 1. A running client.
        guard let names = environment.processNames() else {
            return refuse(SteamUGCResult(result: .steamNotRunning, detail: "the process table could not be read"))
        }
        guard names.contains(ProcessList.steamClientName) else {
            return refuse(SteamUGCResult(result: .steamNotRunning, detail: "no steam_osx process runs; the helper does not start Steam"))
        }
        // The interlock: the real library only for the installed helper or with the variable.
        let isReal = PathTools.comparisonKey(environment.libraryPath) == PathTools.comparisonKey(environment.realLibraryPath)
        if isReal, environment.variables[SteamUGC.allowRealVariable] != "1", !SteamRowCommand.isInstalledHelper(environment.executablePath) {
            return refuse(SteamUGCResult(result: .notAllowed, detail: "the Steam client's library is loaded only by the helper of the installed application (or with \(SteamUGC.allowRealVariable)=1)"))
        }
        // 2 to 4.
        let loaded = environment.makeLibrary?(environment.libraryPath) ?? SteamUGCLoader(path: environment.libraryPath).load()
        let library: any SteamUGCLibrary
        switch loaded {
        case .failure(let result): return refuse(result)
        case .success(let made): library = made
        }
        // 5 and 6.
        return environment.session.run(command, follow: follow, library: library) { emit($0.json) }
    }
}
