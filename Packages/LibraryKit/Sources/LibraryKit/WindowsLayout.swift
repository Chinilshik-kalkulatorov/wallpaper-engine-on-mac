import Foundation

/// The names in the files the owner copies from his Windows PC (increment 9, «Перенести с
/// Windows…»): the folders of a Steam library and of Wallpaper Engine, and the patterns of the
/// Windows paths that `config.json` writes. The layouts are those of `NOTES.md`, "Windows files".
///
/// This file only names things and matches names; it opens nothing. A copied Steam library is not
/// a Steam folder of this Mac: the transfer refuses any chosen folder that is inside one or holds
/// one, so this Mac's Steam files are still opened only through `SteamGate`.
enum WindowsLayout {
    /// The folder of a Steam library (`<library>/steamapps`).
    static let steamLibrary = "steamapps"
    static let workshop = "workshop"
    static let content = "content"
    /// The Workshop manifest of app 431960 in `steamapps/workshop`.
    static let workshopManifest = "appworkshop_\(SteamGate.appID).acf"
    /// `steamapps/workshop/content/431960/<id>/`, and the bare folder of item folders.
    static let appFolder = SteamGate.appID
    static let common = "common"
    /// `steamapps/common/wallpaper_engine`.
    static let wallpaperEngine = "wallpaper_engine"
    static let config = "config.json"
    static let projects = "projects"
    /// The owner's own projects: one freely named folder per wallpaper.
    static let ownProjects = "myprojects"
    /// The stock wallpapers of the base installation.
    static let stockProjects = "defaultprojects"
    /// Wallpaper Engine's own backup of Workshop items, one folder per Workshop id.
    static let backupProjects = "backup"
    static let templates = "templates"
    static let assets = "assets"
    static let shaders = "shaders"
    /// Dated copies of `config.json` that Wallpaper Engine keeps.
    static let configBackups = "config_backups"
    static let bin = "bin"
    /// Wallpaper Engine's cache of Workshop details (`bin/workshopcache.json`).
    static let workshopCache = "workshopcache.json"
    /// `defaultprojects/visibility.json`: which stock wallpapers were hidden.
    static let visibility = "visibility.json"
    static let projectFile = "project.json"

    /// Folders of a copied Steam installation that hold the account's sign-in files and other
    /// private data. The walk never enters them (and so never opens anything in them).
    static let privateSteamFolders: Set<String> = ["userdata", "config", "appcache", "htmlcache", "logs", "dumps"]

    static func lower(_ name: String) -> String { name.precomposedStringWithCanonicalMapping.lowercased() }

    /// True when a folder name is a Workshop id written exactly (digits, no leading zero).
    static func isWorkshopIDName(_ name: String) -> Bool {
        WorkshopID.normalize(name) == name
    }

    /// A folder name that can stand for an item: not empty, not `.` or `..`, no separator and no
    /// control character.
    static func isUsableFolderName(_ name: String) -> Bool {
        guard !name.isEmpty, name != ".", name != "..", name.utf8.count <= 255 else { return false }
        return !name.unicodeScalars.contains { $0 == "/" || $0 == "\\" || $0 == ":" || $0.value < 0x20 || $0.value == 0x7F }
    }

    /// What a Windows path inside `config.json` names. The path is a name only: it is never
    /// opened, whatever drive letter or `..` it has. An item is found by the Workshop id after the
    /// last `431960` folder (`…/431960/<id>/…`), by the id under `projects/backup`, or by the
    /// folder name under `projects/myprojects` or `projects/defaultprojects`.
    static func reference(windowsPath raw: String) -> (reference: WindowsItemReference?, reason: String?) {
        let text = raw.replacingOccurrences(of: "\\", with: "/")
        guard !text.isEmpty, text.utf8.count <= 4096 else { return (nil, "the path is empty or longer than 4096 bytes") }
        let components = text.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        let lowered = components.map(lower)
        if let index = lowered.lastIndex(of: appFolder), index + 1 < components.count {
            let name = components[index + 1]
            if isWorkshopIDName(name) { return (.workshop(name), nil) }
            return (nil, "the folder after \(appFolder) is not a Workshop id")
        }
        if let index = lowered.lastIndex(of: projects), index + 2 < components.count {
            let group = lowered[index + 1]
            let name = components[index + 2]
            guard isUsableFolderName(name) else { return (nil, "the folder name after projects/\(components[index + 1]) cannot be used") }
            switch group {
            case ownProjects: return (.own(name), nil)
            case stockProjects: return (.stock(name), nil)
            case backupProjects:
                if isWorkshopIDName(name) { return (.workshop(name), nil) }
                return (nil, "a folder of projects/backup that is not named by a Workshop id")
            default:
                return (nil, "projects/\(components[index + 1]) is not a folder of wallpapers this transfer knows")
            }
        }
        return (nil, "the path names neither a Workshop item (…/\(appFolder)/<id>/…) nor a folder of projects/myprojects or projects/defaultprojects")
    }
}
