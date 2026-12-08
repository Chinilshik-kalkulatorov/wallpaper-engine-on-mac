import Foundation

/// Every failure this package reports. Malformed input always ends in one of these; no parser traps.
public enum WEKitError: Error, Equatable, Sendable, CustomStringConvertible {
    /// The file system refused an operation (missing file, permissions, no space, existing file).
    case io(String)
    /// The data ended before a field that the layout requires.
    case truncated(String)
    /// A stamp or magic string is not the expected one.
    case badMagic(expected: String, found: String)
    /// A field holds a value the layout does not allow (negative size, range outside the file).
    case invalid(String)
    /// A count or size is above this package's safety limits.
    case limitExceeded(String)
    /// The input is recognised but this package does not implement it.
    case unsupported(String)
    /// An entry or project path that must not be used on disk (absolute, "..", through a symbolic link).
    case unsafePath(name: String, reason: String)
    /// Decompression or image decoding failed.
    case decodeFailed(String)
    /// Something that was asked for does not exist (archive entry, image index, scene file).
    case notFound(String)
    /// The text is not JSON, even with the tolerances this package applies.
    case json(String)

    public var description: String {
        switch self {
        case .io(let message): return message
        case .truncated(let what): return "truncated data: \(what)"
        case .badMagic(let expected, let found): return "unexpected stamp: expected \(expected), found \(found)"
        case .invalid(let what): return "invalid data: \(what)"
        case .limitExceeded(let what): return "limit exceeded: \(what)"
        case .unsupported(let what): return "not supported: \(what)"
        case .unsafePath(let name, let reason): return "unsafe path \(WEKitError.quoted(name)): \(reason)"
        case .decodeFailed(let what): return "decoding failed: \(what)"
        case .notFound(let what): return "not found: \(what)"
        case .json(let message): return "invalid JSON: \(message)"
        }
    }

    /// A name made safe to print: control characters and quotes are escaped, long names are cut.
    static func quoted(_ text: String) -> String {
        var out = "\""
        var count = 0
        for scalar in text.unicodeScalars {
            if count >= 200 {
                out += "..."
                break
            }
            count += 1
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            default:
                if scalar.value < 0x20 || scalar.value == 0x7F {
                    out += String(format: "\\u{%02X}", scalar.value)
                } else {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        return out + "\""
    }
}

extension WEKitError: LocalizedError {
    public var errorDescription: String? { description }
}
