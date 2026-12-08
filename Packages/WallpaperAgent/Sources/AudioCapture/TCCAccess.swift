import AudioCore
import Foundation

/// The two private functions of the TCC framework that read and ask for a privacy permission.
/// There is no public interface for "System Audio Recording Only" (`kTCCServiceAudioCapture`);
/// the open AudioCap sample (insidegui, MIT) reaches them the same way, with `dlopen`. A symbol
/// that is missing leaves its function nil: the permission is then `unknown`, and a request
/// fails with a reason instead of crashing.
public struct TCCFunctions: @unchecked Sendable {
    public static let service = "kTCCServiceAudioCapture"
    public static let frameworkPath = "/System/Library/PrivateFrameworks/TCC.framework/Versions/A/TCC"

    /// `TCCAccessPreflight(service, options)`: no prompt.
    public var preflight: ((CFString) -> Int)?
    /// `TCCAccessRequest(service, options, completion)`: the system prompt.
    public var request: ((CFString, @escaping @Sendable (Bool) -> Void) -> Void)?

    public init(preflight: ((CFString) -> Int)?, request: ((CFString, @escaping @Sendable (Bool) -> Void) -> Void)?) {
        self.preflight = preflight
        self.request = request
    }

    private typealias PreflightFunction = @convention(c) (CFString, CFDictionary?) -> Int
    private typealias RequestFunction = @convention(c) (CFString, CFDictionary?, @convention(block) (Bool) -> Void) -> Void

    /// The functions of this Mac's TCC framework. Loading them asks nothing and shows nothing.
    public static func load() -> TCCFunctions {
        guard let handle = dlopen(frameworkPath, RTLD_NOW) else { return TCCFunctions(preflight: nil, request: nil) }
        var functions = TCCFunctions(preflight: nil, request: nil)
        if let symbol = dlsym(handle, "TCCAccessPreflight") {
            let function = unsafeBitCast(symbol, to: PreflightFunction.self)
            functions.preflight = { service in function(service, nil) }
        }
        if let symbol = dlsym(handle, "TCCAccessRequest") {
            let function = unsafeBitCast(symbol, to: RequestFunction.self)
            functions.request = { service, completion in
                function(service, nil) { granted in completion(granted) }
            }
        }
        return functions
    }

    /// What `TCCAccessPreflight` answers, in words: 0 granted, 1 denied, anything else unknown.
    /// 2 proves nothing: on the owner's Mac (2026-11-29) a helper that had started before he
    /// switched the permission on kept reading 2 for the quarter of an hour it ran afterwards,
    /// while a helper started after the grant read 0. The answer is kept by the process; sound is
    /// the proof (`CaptureEngine.soundHeard`).
    public static func permission(fromPreflight value: Int) -> AudioPermission {
        switch value {
        case 0: return .granted
        case 1: return .denied
        default: return .unknown
        }
    }
}

/// Reads the permission, and asks for it only in the helper's request mode: a helper started
/// for capture never shows the prompt through this (macOS may still show it the first time the
/// aggregate device starts; that is the contract's other way to the prompt).
public final class PermissionAccess: @unchecked Sendable {
    public let mode: HelperMode
    private let functions: TCCFunctions
    /// For the tests: how often each function was called.
    public private(set) var preflightCalls = 0
    public private(set) var requestCalls = 0

    public init(mode: HelperMode, functions: TCCFunctions) {
        self.mode = mode
        self.functions = functions
    }

    /// No prompt.
    public func preflight() -> AudioPermission {
        guard let preflight = functions.preflight else { return .unknown }
        preflightCalls += 1
        return TCCFunctions.permission(fromPreflight: preflight(TCCFunctions.service as CFString))
    }

    /// The system prompt, only in request mode. `completion` gets true or false, or nil when it
    /// could not be asked (wrong mode, symbol missing), with the reason.
    public func request(_ completion: @escaping @Sendable (Bool?, String?) -> Void) {
        guard mode == .requestPermission else {
            completion(nil, "the permission is asked for only by a helper started with --request-permission")
            return
        }
        guard let request = functions.request else {
            completion(nil, "this macOS has no TCCAccessRequest to ask with")
            return
        }
        requestCalls += 1
        request(TCCFunctions.service as CFString) { granted in completion(granted, nil) }
    }
}
