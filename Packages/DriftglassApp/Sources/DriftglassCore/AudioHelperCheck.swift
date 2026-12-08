import Foundation
import Security

/// What the bundle's self-test checks about `Contents/Helpers/Driftglass Audio.app` (increment 6
/// contract, "Bundle"): its Info.plist (identifier, the usage text, `LSUIElement`), its one
/// entitlement, the hardened runtime, and that the designated requirements of the helper and of
/// the app name the certificate of the local signing identity when there is one. Read with the
/// Security framework from the files; nothing is started, signed or changed.
public enum AudioHelperCheck {
    public static let bundleName = "Driftglass Audio.app"
    public static let identifier = "local.driftglass.audio"
    public static let executable = "driftglass-audio"
    public static let entitlement = "com.apple.security.device.audio-input"
    /// `CFBundleName` of the helper: the name the program is seen under on this Mac.
    public static let visibleName = "Wallpaper Engine"
    /// `CFBundleDisplayName` of the helper: its file name without the extension.
    public static let displayName = "Driftglass Audio"

    /// What a signature says, as far as the check needs it.
    public struct Signature: Equatable, Sendable {
        public var identifier: String?
        /// The names of the entitlements.
        public var entitlements: [String]
        public var hardenedRuntime: Bool
        /// The designated requirement as text (`identifier "…" and certificate leaf = H"…"`, or
        /// `cdhash H"…"` for an ad-hoc signature).
        public var designatedRequirement: String?
        /// False when the code does not match its signature.
        public var valid: Bool

        public init(identifier: String?, entitlements: [String], hardenedRuntime: Bool, designatedRequirement: String?, valid: Bool) {
            self.identifier = identifier
            self.entitlements = entitlements
            self.hardenedRuntime = hardenedRuntime
            self.designatedRequirement = designatedRequirement
            self.valid = valid
        }
    }

    /// Reads the signature of a program or a bundle; nil when it carries none that can be read.
    public static func signature(of url: URL) -> Signature? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else { return nil }
        var raw: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSSigningInformation | kSecCSRequirementInformation)
        guard SecCodeCopySigningInformation(code, flags, &raw) == errSecSuccess, let info = raw as? [String: Any] else { return nil }
        // An unsigned file answers with no identifier at all.
        guard let identifier = info[kSecCodeInfoIdentifier as String] as? String else { return nil }
        let entitlements = (info[kSecCodeInfoEntitlementsDict as String] as? [String: Any]).map { Array($0.keys).sorted() } ?? []
        let codeFlags = (info[kSecCodeInfoFlags as String] as? NSNumber)?.uint32Value ?? 0
        var requirement: SecRequirement?
        var text: CFString?
        if SecCodeCopyDesignatedRequirement(code, [], &requirement) == errSecSuccess, let requirement {
            _ = SecRequirementCopyString(requirement, [], &text)
        }
        let valid = SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSCheckAllArchitectures), nil) == errSecSuccess
        return Signature(identifier: identifier, entitlements: entitlements,
                         hardenedRuntime: codeFlags & SecCodeSignatureFlags.runtime.rawValue != 0,
                         designatedRequirement: text as String?, valid: valid)
    }

    /// The hash of the certificate a designated requirement names (`certificate leaf = H"…"`),
    /// lower case; nil for one that names none (ad hoc).
    public static func certificateLeaf(in requirement: String?) -> String? {
        guard let requirement, let range = requirement.range(of: "certificate leaf = H\"") else { return nil }
        let rest = requirement[range.upperBound...]
        guard let end = rest.firstIndex(of: "\"") else { return nil }
        let hash = rest[..<end].lowercased()
        return hash.isEmpty || !hash.allSatisfy(\.isHexDigit) ? nil : hash
    }

    /// Everything wrong with the helper, in words; empty when it is right. `certificate` is the
    /// hash of the local signing identity when the build used it (nil: ad hoc, or not known).
    public static func problems(info: [String: Any], helper: Signature?, app: Signature?, certificate: String?) -> [String] {
        var problems: [String] = []
        if info["CFBundleIdentifier"] as? String != identifier { problems.append("CFBundleIdentifier is \(info["CFBundleIdentifier"] ?? "absent"), not \(identifier)") }
        if info["CFBundleExecutable"] as? String != executable { problems.append("CFBundleExecutable is \(info["CFBundleExecutable"] ?? "absent"), not \(executable)") }
        // Increment 11 (the name): the helper is seen as «Wallpaper Engine» too. Its raw display
        // name equals its file name, so that the names of its InfoPlist.strings are the ones shown.
        for (key, wanted) in [("CFBundleName", visibleName), ("CFBundleDisplayName", displayName)] where info[key] as? String != wanted {
            problems.append("\(key) is \(info[key] ?? "absent"), not \(wanted)")
        }
        if (info["LSUIElement"] as? Bool) != true && (info["LSUIElement"] as? String) != "1" { problems.append("LSUIElement is not true") }
        let usage = (info["NSAudioCaptureUsageDescription"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if usage.isEmpty {
            problems.append("NSAudioCaptureUsageDescription is missing")
        } else if !usage.unicodeScalars.contains(where: { (0x0400...0x04FF).contains($0.value) }) {
            problems.append("NSAudioCaptureUsageDescription is not in Russian")
        }
        guard let helper else { return problems + ["the helper carries no signature that can be read"] }
        if !helper.valid { problems.append("the helper does not match its signature") }
        if helper.identifier != identifier { problems.append("the helper is signed as \(helper.identifier ?? "?"), not \(identifier)") }
        if helper.entitlements != [entitlement] { problems.append("the helper's entitlements are [\(helper.entitlements.joined(separator: ", "))], not [\(entitlement)]") }
        if !helper.hardenedRuntime { problems.append("the helper is not signed with the hardened runtime") }
        if let certificate = certificate?.lowercased(), !certificate.isEmpty {
            if certificateLeaf(in: helper.designatedRequirement) != certificate {
                problems.append("the helper's designated requirement does not name the certificate \(certificate): \(helper.designatedRequirement ?? "none")")
            }
            if certificateLeaf(in: app?.designatedRequirement) != certificate {
                problems.append("the app's designated requirement does not name the certificate \(certificate): \(app?.designatedRequirement ?? "none")")
            }
        } else if let appLeaf = certificateLeaf(in: app?.designatedRequirement), certificateLeaf(in: helper.designatedRequirement) != appLeaf {
            // The build's identity is not known here, but the app names one: the helper must name the same.
            problems.append("the app names the certificate \(appLeaf) and the helper does not: \(helper.designatedRequirement ?? "none")")
        }
        return problems
    }
}
