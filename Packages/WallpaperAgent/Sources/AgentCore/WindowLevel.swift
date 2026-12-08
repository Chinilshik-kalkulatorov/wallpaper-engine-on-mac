import Foundation

/// The candidate levels for the wallpaper window. AppKit has no public desktop level constant; the
/// numbers come from `CGWindowLevelForKey(.desktopWindow)` and `.desktopIconWindow` at run time.
///
/// See NOTES.md (experiment E3) for what each of them does on macOS 26.5.2.
public enum WindowLevelChoice: String, CaseIterable, Codable, Sendable {
    /// `kCGDesktopWindowLevel`: the level the system reserves for desktop pictures.
    case desktop = "desktop"
    /// One above the desktop level (the choice of LivePaper and ScreenPlay).
    case desktopPlusOne = "desktop+1"
    /// One below the level of the Finder desktop-icon window.
    case belowIcons = "below-icons"

    /// The level settled by experiment E3 on this Mac. It is the default.
    public static let proven: WindowLevelChoice = .desktop

    public func level(desktop: Int, desktopIcon: Int) -> Int {
        switch self {
        case .desktop: return desktop
        case .desktopPlusOne: return desktop + 1
        case .belowIcons: return desktopIcon - 1
        }
    }

    /// Accepts the canonical names and a few obvious spellings.
    public init?(argument: String) {
        switch argument.lowercased().replacingOccurrences(of: "_", with: "-") {
        case "desktop", "desktop+0": self = .desktop
        case "desktop+1", "desktop-plus-one", "desktop-plus-1": self = .desktopPlusOne
        case "below-icons", "icons-1", "desktop-icon-1": self = .belowIcons
        default: return nil
        }
    }

    public static var argumentList: String {
        allCases.map(\.rawValue).joined(separator: ", ")
    }
}

/// Keeps the video layer no larger than the physical panel.
///
/// On a scaled HiDPI mode the backing store is larger than the panel (here 2940x1912 backing pixels
/// for a 2560x1664 panel). Rendering at the backing size would be work the panel cannot show.
public enum LayerSizing {
    /// Pixels per point for the video layer: the backing scale, lowered until the layer fits into
    /// `panelPixels` in both dimensions. Returns the backing scale when the panel size is unknown.
    public static func cappedScale(pointWidth: Double, pointHeight: Double, backingScale: Double,
                                   panelPixelWidth: Double?, panelPixelHeight: Double?) -> Double {
        guard pointWidth > 0, pointHeight > 0, backingScale > 0 else { return max(backingScale, 1) }
        var scale = backingScale
        if let panelPixelWidth, panelPixelWidth > 0 {
            scale = min(scale, panelPixelWidth / pointWidth)
        }
        if let panelPixelHeight, panelPixelHeight > 0 {
            scale = min(scale, panelPixelHeight / pointHeight)
        }
        return scale
    }

    /// The layer size in whole pixels for a point size and scale.
    public static func pixelSize(pointWidth: Double, pointHeight: Double, scale: Double) -> (width: Int, height: Int) {
        (Int((pointWidth * scale).rounded()), Int((pointHeight * scale).rounded()))
    }
}
