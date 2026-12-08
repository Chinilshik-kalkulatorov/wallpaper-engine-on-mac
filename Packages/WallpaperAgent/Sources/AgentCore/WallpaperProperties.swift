import Foundation
import WEKit

public struct PropertyError: Error, Equatable, Sendable, CustomStringConvertible {
    public let description: String
    public init(_ description: String) { self.description = description }
}

/// The user properties of one wallpaper: what the item declares (from WEKit), the values of a
/// preset, and the overrides given with `set` and `set-properties`.
///
/// The value in force for a property is the override when there is one, otherwise the preset's
/// value, otherwise the default of the item. An override is only ever stored after it passed
/// `validate`, in the JSON type the item itself uses, so everything downstream (the page, the
/// status, the saved state) sees values the item's author could have written.
public struct PropertySet: Equatable, Sendable {
    /// The declared properties, in the item's own order.
    public let declared: [UserProperty]
    private let project: Project?
    /// The preset's values that passed validation.
    public private(set) var presetValues: [String: JSONValue] = [:]
    public private(set) var overrides: [String: JSONValue] = [:]
    /// What had to be skipped: preset values the base item does not accept.
    public private(set) var issues: [String] = []
    /// Round 3 of 1.0.0 (capability `web-user-files`): the wallpaper is a web page, so its `file`
    /// and `directory` properties also take a file or folder of this Mac that the owner chose (an
    /// absolute path in `set` or `set-properties`; never from a preset).
    public let takesUserFiles: Bool

    public init(item: ResolvedItem) {
        self.init(declared: item.properties, project: item.project, preset: item.preset?.values ?? [], takesUserFiles: item.kind == .web)
    }

    public init(declared: [UserProperty], project: Project? = nil, preset: [Project.PresetValue] = [], takesUserFiles: Bool = false) {
        self.declared = declared
        self.project = project
        self.takesUserFiles = takesUserFiles
        for entry in preset {
            // A preset stores either the bare value or an object that carries it.
            var raw = entry.value
            if case .object = raw, !raw["value"].isNull { raw = raw["value"] }
            guard var value = Self.controlValue(raw) else {
                issues.append("preset value of \"\(entry.name)\" is \(raw.typeName) and was skipped")
                continue
            }
            // Round 2 of 1.0.0: Wallpaper Engine writes a slider's value as text now and then
            // (`"10"`), and a switch's as `"true"`, `"0"` or 1; read the way the item's own
            // default is read (WEKit's `looseDouble` and `looseBool`).
            if let kind = property(named: entry.name)?.kind {
                switch (kind, value) {
                case (.slider, .string):
                    if let number = raw.looseDouble, number.isFinite { value = .number(number) }
                case (.bool, .string), (.bool, .number):
                    if let flag = raw.looseBool { value = .bool(flag) }
                default:
                    break
                }
            }
            switch validate(name: entry.name, value: value, fromOwner: false) {
            case .success(let accepted): presetValues[entry.name] = accepted
            case .failure(let error): issues.append("preset: \(error.description); skipped")
            }
        }
    }

    /// Adds a remark to `issues` (something about the wallpaper that was skipped or assumed
    /// outside the property values themselves).
    public mutating func note(_ issue: String) {
        issues.append(issue)
    }

    public func property(named name: String) -> UserProperty? {
        declared.first { $0.name == name }
    }

    /// The types `set` and `set-properties` take a value for.
    public static func isSettable(_ kind: UserProperty.Kind) -> Bool {
        switch kind {
        case .color, .slider, .bool, .combo, .textinput: return true
        case .text, .file, .directory, .scenetexture, .usershortcut, .group, .unknown: return false
        }
    }

    // MARK: Validation

    /// Whether a slider takes fractions. Wallpaper Engine's editor makes a slider of whole numbers
    /// unless the property says `"fraction": true`, so a page may rely on whole numbers (an array
    /// length, a loop bound). Without the flag, a slider whose default, step, minimum or maximum
    /// is itself a fraction evidently takes fractions too; `"fraction": false` always means whole
    /// numbers.
    public static func takesFractions(_ property: UserProperty) -> Bool {
        if let fraction = property.fraction { return fraction }
        var numbers = [property.step, property.minimum, property.maximum].compactMap { $0 }
        // The default may be written as a string ("0.5"), as Wallpaper Engine's editor does for some items.
        if let value = property.rawDefault.looseDouble { numbers.append(value) }
        return numbers.contains { $0.isFinite && $0 != $0.rounded() }
    }

    /// Checks one value against the declared type, range and options. Returns the value in the
    /// JSON type the item uses, or the reason it is refused. `fromOwner`: the value comes from a
    /// request (`set`, `set-properties`) or was saved from one, not from a preset: only then may a
    /// `file` or `directory` property of a web wallpaper name a file or folder of this Mac.
    public func validate(name: String, value: ControlValue, fromOwner: Bool = true) -> Result<JSONValue, PropertyError> {
        guard let property = property(named: name) else {
            let known = declared.filter { Self.isSettable($0.kind) }.map(\.name)
            let list = known.isEmpty ? "the wallpaper declares no property that can be set"
                : "it has: " + known.prefix(40).joined(separator: ", ") + (known.count > 40 ? ", ..." : "")
            return .failure(PropertyError("the wallpaper has no property named \"\(name)\" (\(list))"))
        }
        func wrongType(_ wanted: String) -> Result<JSONValue, PropertyError> {
            .failure(PropertyError("property \"\(name)\" is a \(Self.describe(property.kind)) and takes \(wanted), not \(Self.describe(value))"))
        }
        switch property.kind {
        case .bool:
            guard case .bool(let flag) = value else { return wrongType("true or false") }
            return .success(.bool(flag))
        case .slider:
            guard case .number(let number) = value else { return wrongType("a number") }
            if let minimum = property.minimum, number < minimum {
                return .failure(PropertyError("property \"\(name)\": \(Self.text(number)) is below its minimum \(Self.text(minimum))"))
            }
            if let maximum = property.maximum, number > maximum {
                return .failure(PropertyError("property \"\(name)\": \(Self.text(number)) is above its maximum \(Self.text(maximum))"))
            }
            if !Self.takesFractions(property), number != number.rounded() {
                return .failure(PropertyError("property \"\(name)\" is a slider of whole numbers and does not take \(Self.text(number))"))
            }
            return .success(Self.json(number))
        case .color:
            guard case .string(let text) = value else { return wrongType("a string \"r g b\"") }
            let parts = text.split(separator: " ", omittingEmptySubsequences: true)
            let numbers = parts.compactMap { Double($0) }
            guard parts.count == 3, numbers.count == 3, numbers.allSatisfy({ $0.isFinite && $0 >= 0 && $0 <= 1 }) else {
                return .failure(PropertyError("property \"\(name)\" is a colour and takes \"r g b\" with three numbers from 0 to 1, not \"\(text)\""))
            }
            // Written out again, so the page gets plain decimal numbers whatever spelling came in.
            return .success(.string(numbers.map(Self.text).joined(separator: " ")))
        case .combo:
            guard !property.options.isEmpty else {
                return .failure(PropertyError("property \"\(name)\" is a choice without options, so no value can be set"))
            }
            // The authored value is handed on, because pages compare it strictly.
            if let exact = property.options.first(where: { Self.controlValue($0.value) == value }) {
                return .success(exact.value)
            }
            let wanted: String
            switch value {
            case .string(let text): wanted = text
            case .number(let number): wanted = Self.text(number)
            case .bool(let flag): wanted = flag ? "true" : "false"
            }
            if let loose = property.options.first(where: { $0.value.looseString == wanted }) {
                return .success(loose.value)
            }
            let allowed = property.options.prefix(40).compactMap { $0.value.looseString }.joined(separator: ", ")
            return .failure(PropertyError("property \"\(name)\" has no option \(Self.describe(value)) (its options: \(allowed))"))
        case .textinput:
            guard case .string(let text) = value else { return wrongType("a string") }
            return .success(.string(text))
        case .file, .directory:
            // Round 2 of 1.0.0: what a preset names in its own folder, `files/…` for a file and
            // `directories/…` for a folder; `""` is none. The page gets an address the item
            // scheme serves from the preset's folder (`PresetAddress`). A path of the Windows
            // PC the preset was made on names nothing here.
            guard case .string(let text) = value else { return wrongType("a string") }
            if text.isEmpty { return .success(.string("")) }
            let folder = property.kind == .directory
            // Round 3 of 1.0.0: a file or folder of this Mac the owner chose for a web wallpaper,
            // served read-only by the item scheme under `~user/` (`WebUserFiles`).
            if text.hasPrefix("/"), fromOwner, takesUserFiles {
                let path = URL(fileURLWithPath: text).standardizedFileURL.path
                guard WebUserFiles.isUsablePath(path) else {
                    return .failure(PropertyError("property \"\(name)\": \"\(LogText.sanitized(text, limit: 200))\" is not a usable path"))
                }
                var info = stat()
                guard stat(path, &info) == 0 else {
                    return .failure(PropertyError("property \"\(name)\" names \(path), which does not exist"))
                }
                let isFolder = (info.st_mode & S_IFMT) == S_IFDIR, isFile = (info.st_mode & S_IFMT) == S_IFREG
                guard folder ? isFolder : isFile else {
                    return .failure(PropertyError("property \"\(name)\" is a \(folder ? "folder" : "file") and \(path) is not a \(folder ? "folder" : "regular file")"))
                }
                guard access(path, R_OK) == 0 else {
                    return .failure(PropertyError("property \"\(name)\" names \(path), which cannot be read"))
                }
                return .success(.string(path))
            }
            guard let address = PresetAddress.relative(forPresetValue: text, directory: folder) else {
                return .failure(PropertyError("property \"\(name)\" is a \(folder ? "folder" : "file") and takes a path inside the preset's own "
                    + "\(folder ? "directories/" : "files/") folder" + (takesUserFiles ? " or the absolute path of a \(folder ? "folder" : "file") of this Mac" : "")
                    + ", not a path elsewhere"))
            }
            return .success(.string(address))
        case .scenetexture, .usershortcut:
            return .failure(PropertyError("property \"\(name)\" is of type \(property.kind.rawValue); setting it is not supported yet"))
        case .text, .group, .unknown:
            return .failure(PropertyError("property \"\(name)\" has no value that can be set"
                + (property.kind == .unknown ? " (type \"\(property.rawType ?? "none")\")" : "")))
        }
    }

    /// Takes the given values as overrides, all of them or none: the first refused value ends the
    /// call with its reason and nothing is changed. With `replacing`, earlier overrides are dropped
    /// first (a `set`); without it they stay (a `set-properties`). Returns the names whose value in
    /// force changed, in the item's order.
    public mutating func apply(_ values: [String: ControlValue], replacing: Bool) -> Result<[String], PropertyError> {
        var accepted: [String: JSONValue] = [:]
        // In a fixed order, so the same request always reports the same first error.
        for name in values.keys.sorted() {
            guard let value = values[name] else { continue }
            switch validate(name: name, value: value) {
            case .success(let json): accepted[name] = json
            case .failure(let error): return .failure(error)
            }
        }
        let before = effectiveValues()
        if replacing { overrides.removeAll() }
        for (name, value) in accepted { overrides[name] = value }
        let after = effectiveValues()
        return .success(declared.map(\.name).filter { before[$0] != after[$0] })
    }

    /// Like `apply`, for values that were saved by an earlier agent: one that the item no longer
    /// accepts is skipped and noted instead of refusing the wallpaper.
    public mutating func restore(_ values: [String: ControlValue]) {
        for name in values.keys.sorted() {
            guard let value = values[name] else { continue }
            switch validate(name: name, value: value) {
            case .success(let json): overrides[name] = json
            case .failure(let error): issues.append("saved value: \(error.description); skipped")
            }
        }
    }

    // MARK: Values

    /// The value in force, in the item's JSON type. `.null` for a property without a value.
    public func effectiveValue(of property: UserProperty) -> JSONValue {
        overrides[property.name] ?? presetValues[property.name] ?? property.rawDefault
    }

    private func effectiveValues() -> [String: JSONValue] {
        var values: [String: JSONValue] = [:]
        for property in declared { values[property.name] = effectiveValue(of: property) }
        return values
    }

    /// The overrides as they are saved and sent back over the socket.
    public var overrideValues: [String: ControlValue] {
        overrides.compactMapValues(Self.controlValue)
    }

    /// The `directory` properties whose value in force names a folder of the preset
    /// (`directories/…`), by name: what a page is handed the files of.
    public var directoryAddresses: [String: PresetDirectory] {
        var found: [String: PresetDirectory] = [:]
        for property in declared where property.kind == .directory {
            if case .string(let path) = effectiveValue(of: property), !path.isEmpty,
               overrides[property.name] != nil || presetValues[property.name] != nil,
               let address = self.address(forValue: path, directory: true, chosen: userFiles) {
                // Everything but "ondemand" hands the page the whole list.
                found[property.name] = PresetDirectory(address: address, fetchAll: property.raw["mode"].looseString != "ondemand",
                                                       userFolder: path.hasPrefix("/") ? path : nil)
            }
        }
        return found
    }

    /// The address a page gets for the value of a `file` or `directory` property: a preset's
    /// `files/…` or `directories/…`, or (round 3) a file or folder the owner chose, by its opaque
    /// address `~user/f<n>/<name>` or `~user/d<n>` (`chosen`: `userFiles`), never by its path.
    func address(forValue path: String, directory: Bool, chosen: WebUserFiles) -> String? {
        if path.hasPrefix("/") { return directory ? chosen.address(forFolder: path) : chosen.address(forFile: path) }
        return PresetAddress.address(forPresetValue: path, directory: directory)
    }

    /// Round 3 of 1.0.0 (capability `web-user-files`): the files and folders of this Mac the
    /// owner chose for the `file` and `directory` properties in force: what the item scheme
    /// serves under `~user/`, and nothing else of the disk.
    public var userFiles: WebUserFiles {
        guard takesUserFiles else { return WebUserFiles() }
        var files: [String] = [], folders: [String] = []
        for property in declared where property.kind == .file || property.kind == .directory {
            guard overrides[property.name] != nil, case .string(let path) = effectiveValue(of: property), path.hasPrefix("/"),
                  WebUserFiles.isUsablePath(path) else { continue }
            if property.kind == .file { files.append(path) } else { folders.append(path) }
        }
        return WebUserFiles(files: files, folders: folders)
    }

    /// True when a change of these names changes what the item scheme serves (a `file` or
    /// `directory` property): a page that runs is then loaded again.
    public func changesUserFiles(_ names: [String]) -> Bool {
        takesUserFiles && names.contains { name in
            guard let kind = property(named: name)?.kind else { return false }
            return kind == .file || kind == .directory
        }
    }

    /// The properties for a renderer, in the shape Wallpaper Engine hands to a web page: every
    /// property is its own object from `project.json` with `value` set to the value in force.
    /// `names` limits the payload to those properties; nil means all of them.
    public func payload(names: [String]? = nil) -> PropertyPayload {
        var pairs: [(String, JSONValue)] = []
        var listed: [String] = []
        let wanted = names.map(Set.init)
        let chosen = userFiles
        for property in declared {
            if let wanted, !wanted.contains(property.name) { continue }
            // A property that is not an object (a damaged file) has nothing to hand over.
            guard case .object(var object) = property.raw else { continue }
            if overrides[property.name] != nil || presetValues[property.name] != nil {
                var value = effectiveValue(of: property)
                // A preset's file or folder: the page gets the address the item scheme serves.
                if property.kind == .file || property.kind == .directory, case .string(let path) = value, !path.isEmpty {
                    value = .string(address(forValue: path, directory: property.kind == .directory, chosen: chosen) ?? "")
                }
                object["value"] = value
            }
            pairs.append((property.name, .object(object)))
            listed.append(property.name)
        }
        return PropertyPayload(names: listed, json: JSONValue.object(JSONObject(pairs)).serialized(pretty: false))
    }

    /// The declared properties for the status reply.
    public func states() -> [PropertyState] {
        declared.map { property in
            let source = overrides[property.name] != nil ? "override" : (presetValues[property.name] != nil ? "preset" : "default")
            let options: [PropertyState.Option]? = property.options.isEmpty ? nil : property.options.compactMap { option in
                Self.controlValue(option.value).map { PropertyState.Option(label: label(option.label), value: $0) }
            }
            let type = property.kind == .unknown ? (property.rawType ?? "unknown") : property.kind.rawValue
            return PropertyState(name: property.name, type: type, label: label(property.label ?? property.name),
                                 settable: Self.isSettable(property.kind)
                                    || (takesUserFiles && (property.kind == .file || property.kind == .directory)),
                                 value: Self.controlValue(effectiveValue(of: property), kind: property.kind),
                                 defaultValue: Self.controlValue(property.rawDefault, kind: property.kind), source: source,
                                 min: property.minimum, max: property.maximum, step: property.step,
                                 fraction: property.kind == .slider ? Self.takesFractions(property) : nil, options: options)
        }
    }

    private func label(_ text: String) -> String {
        project?.localized(text) ?? text
    }

    // MARK: Conversions

    /// The value of a property in the type its kind takes, for the status. Real items write
    /// the default of a slider or of a switch as a string now and then (`"value": "150"`,
    /// `"value": "true"`): a client that shows a slider needs the number and one that shows a
    /// switch the flag, read the way WEKit reads them (`looseDouble`, `looseBool`). The page or
    /// scene still gets the value exactly as the item wrote it (`payload`).
    static func controlValue(_ value: JSONValue, kind: UserProperty.Kind) -> ControlValue? {
        switch (kind, value) {
        case (.slider, .string):
            if let number = value.looseDouble, number.isFinite { return .number(number) }
        case (.bool, .string), (.bool, .int), (.bool, .double):
            if let flag = value.looseBool { return .bool(flag) }
        default:
            break
        }
        return controlValue(value)
    }

    static func controlValue(_ value: JSONValue) -> ControlValue? {
        switch value {
        case .bool(let flag): return .bool(flag)
        case .int(let number): return .number(Double(number))
        case .double(let number): return number.isFinite ? .number(number) : nil
        case .string(let text): return .string(text)
        case .null, .array, .object: return nil
        }
    }

    /// A whole number stays an integer, as an author would have written it.
    private static func json(_ number: Double) -> JSONValue {
        if number == number.rounded(), abs(number) < 9.0e15 { return .int(Int64(number)) }
        return .double(number)
    }

    private static func text(_ number: Double) -> String {
        ControlValue.number(number).displayText
    }

    private static func describe(_ value: ControlValue) -> String {
        switch value {
        case .bool(let flag): return flag ? "true" : "false"
        case .number(let number): return "the number \(text(number))"
        case .string(let text): return "the string \"\(text)\""
        }
    }

    private static func describe(_ kind: UserProperty.Kind) -> String {
        switch kind {
        case .bool: return "checkbox"
        case .slider: return "slider"
        case .color: return "colour"
        case .combo: return "choice"
        case .textinput: return "text field"
        default: return kind.rawValue
        }
    }
}
