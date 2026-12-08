import Foundation

/// JSON that came from outside this Mac (a page or a reply of Steam, a page the owner saved).
///
/// `JSONSerialization` reads nested objects by recursion and gives up only at 512 levels. A Swift
/// concurrency thread has a stack of 512 KB, which about 480 levels of nested objects use up: a
/// reply made of `{"a":{"a":…` ended the process with a bus error instead of an error. So the
/// bytes are scanned once for the depth of their brackets (outside strings) first, and anything
/// deeper than `maximumDepth` is not handed to the parser at all. Steam's pages nest about a
/// dozen levels.
enum BoundedJSON {
    static let maximumDepth = 64

    /// False when `{` and `[` outside strings nest deeper than `limit` anywhere in the bytes.
    /// For bytes that are JSON this is the nesting of the value; for anything else the parser
    /// refuses the text at its first error, before which it and this scan agree about strings.
    static func nestsWithin(_ data: Data, limit: Int = maximumDepth) -> Bool {
        data.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) -> Bool in
            var depth = 0
            var inString = false
            var escaped = false
            for byte in buffer {
                if inString {
                    if escaped {
                        escaped = false
                    } else if byte == 0x5C {
                        escaped = true
                    } else if byte == 0x22 {
                        inString = false
                    }
                } else if byte == 0x22 {
                    inString = true
                } else if byte == 0x7B || byte == 0x5B {
                    depth += 1
                    if depth > limit { return false }
                } else if byte == 0x7D || byte == 0x5D {
                    if depth > 0 { depth -= 1 }
                }
            }
            return true
        }
    }

    /// The value of the JSON text; nil when it is not JSON or nests deeper than `maximumDepth`.
    static func value(_ data: Data) -> Any? {
        guard nestsWithin(data) else { return nil }
        return try? JSONSerialization.jsonObject(with: data)
    }

    static func object(_ data: Data) -> [String: Any]? {
        value(data) as? [String: Any]
    }
}
