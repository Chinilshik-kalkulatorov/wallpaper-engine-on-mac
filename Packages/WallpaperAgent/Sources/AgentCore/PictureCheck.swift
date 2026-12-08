import Foundation

/// What the agent found out by looking at the frames of a scene (`renderer.scene.picture`,
/// capability `picture-check`; docs/02-architecture.md, "Agent: a scene that draws nothing").
public enum PictureVerdict: String, Codable, Equatable, Sendable, CaseIterable {
    /// Not looked at long enough yet.
    case unchecked
    /// At least one look found more than one colour: the scene draws something.
    case ok
    /// Every pixel of every look was the same colour: the scene loaded and draws nothing.
    case blank
}

/// One point of a frame: the three colour channels, 0 to 255. The alpha channel of a frame is
/// not looked at (the layer that shows the frame is opaque).
public struct PicturePoint: Equatable, Sendable {
    public var red: UInt8
    public var green: UInt8
    public var blue: UInt8

    public init(red: UInt8, green: UInt8, blue: UInt8) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    /// A pixel as it lies in a frame of a scene host: blue, green, red, alpha in memory, which
    /// is this number on a little-endian machine.
    public init(bgra value: UInt32) {
        self.init(red: UInt8((value >> 16) & 0xFF), green: UInt8((value >> 8) & 0xFF), blue: UInt8(value & 0xFF))
    }
}

/// The check itself, without a frame or a clock: the looks are handed to it, and it says what
/// the picture is.
///
/// A scene can load "ok" and draw one flat colour (a model the engine reads and cannot draw, a
/// shader that comes out black). The load report does not show that; only the frames do. So
/// the agent looks at the frame on display at 1, 2, 3 and 4 s of the scene's playing time after
/// the first frame. A look reads **every pixel** of the frame (the lowest and highest value of
/// each channel): a scene whose only drawing is a thin line or a small dot is a picture too,
/// and a grid of points misses it (review of increment 5: a line 2 pixels thick was missed at
/// 94 % of its places by a grid of 384 points). When every pixel of every look has the same
/// colour, within `tolerance` of 255 per channel, the picture is `blank`. As soon as one look
/// is not uniform (in itself, or against the looks before it: a flat colour that changes is a
/// picture too) it is `ok` and the looking ends. Four looks and not one, because a scene may
/// fade in.
///
/// A `blank` verdict is not final: the frame is looked at again every `againEvery` seconds of
/// playing time for as long as the picture is blank, and the first look that finds a picture
/// makes it `ok` (a scene that is black for longer than the four looks take).
public struct PictureCheck: Equatable, Sendable {
    /// Seconds of playing time after the first frame at which the frame is looked at.
    public static let lookTimes: [Double] = [1, 2, 3, 4]
    /// Two channel values of 255 apart are still the same colour (dithering, a codec's noise).
    public static let tolerance = 2
    /// Seconds of playing time between the looks at a picture that was found blank.
    public static let againEvery: Double = 5

    /// The times of this check (the default, or shorter ones for a test).
    public let times: [Double]
    /// Seconds between the looks at a blank picture (the default, or shorter for a test).
    public let again: Double
    public private(set) var verdict = PictureVerdict.unchecked
    /// Looks of the check proper taken so far (at most `times.count`).
    public private(set) var looks = 0
    /// Looks taken after the picture was found blank.
    public private(set) var laterLooks = 0
    /// Looks that did not count because the scene reads sound and heard none while its frame
    /// was one colour (increment 6: a scene that reads sound is not judged blank from silent
    /// looks), and the playing time the check was put off by for them.
    public private(set) var silentLooks = 0
    public private(set) var postponed: Double = 0
    /// True while the last look was such a silent one: the check waits for sound.
    public private(set) var waitsForSound = false
    /// Seconds of playing time a silent look puts the next look off by.
    public static let silentLookDelay: Double = 2
    /// The same while it is not known yet whether the scene reads sound (its host's first
    /// `stats` line is at most two seconds away).
    public static let unknownLookDelay: Double = 0.5
    private var lowest: [UInt8] = [255, 255, 255]
    private var highest: [UInt8] = [0, 0, 0]

    public init(times: [Double] = PictureCheck.lookTimes, again: Double = PictureCheck.againEvery) {
        let usable = times.filter { $0.isFinite && $0 >= 0 }.sorted()
        self.times = usable.isEmpty ? PictureCheck.lookTimes : usable
        self.again = again.isFinite && again > 0 ? again : PictureCheck.againEvery
    }

    /// A check whose answer is known already (the engine was looked at a moment ago).
    public init(known verdict: PictureVerdict, colour: PicturePoint? = nil, times: [Double] = PictureCheck.lookTimes,
                again: Double = PictureCheck.againEvery) {
        self.init(times: times, again: again)
        self.verdict = verdict
        if verdict != .unchecked { looks = self.times.count }
        if let colour {
            lowest = [colour.red, colour.green, colour.blue]
            highest = lowest
        }
    }

    /// The playing time at which the next look is due: the times of the check, then, while the
    /// picture is blank, every `again` seconds after the last one. Nil once the picture is ok.
    public var nextLookTime: Double? {
        switch verdict {
        case .unchecked: return looks < times.count ? times[looks] + postponed : nil
        case .blank: return duration + postponed + Double(laterLooks + 1) * again
        case .ok: return nil
        }
    }

    /// The playing time the check proper takes (its last look).
    public var duration: Double { times.last ?? 0 }

    /// The one colour of a blank picture (the middle of what was seen), or of the looks so far
    /// while they are all uniform. Nil before the first look and for a picture that is `ok`.
    public var colour: PicturePoint? {
        guard looks > 0, verdict != .ok, zip(lowest, highest).allSatisfy({ $0 <= $1 }) else { return nil }
        func middle(_ index: Int) -> UInt8 { UInt8((Int(lowest[index]) + Int(highest[index])) / 2) }
        return PicturePoint(red: middle(0), green: middle(1), blue: middle(2))
    }

    /// Takes one look: the lowest and the highest value of each channel over the frame on
    /// display. Returns the verdict after it. While the picture is unchecked this is a look of
    /// the check; while it is blank it is one of the later looks, which can only make it `ok`.
    /// After `ok` nothing changes.
    @discardableResult
    public mutating func look(lowest low: PicturePoint, highest high: PicturePoint) -> PictureVerdict {
        guard verdict != .ok else { return verdict }
        let lows = [low.red, low.green, low.blue], highs = [high.red, high.green, high.blue]
        for index in 0..<3 {
            lowest[index] = min(lowest[index], lows[index], highs[index])
            highest[index] = max(highest[index], lows[index], highs[index])
        }
        let apart = (0..<3).contains(where: { Int(highest[$0]) - Int(lowest[$0]) > Self.tolerance })
        waitsForSound = false
        if verdict == .blank {
            laterLooks += 1
            if apart { verdict = .ok }
            return verdict
        }
        looks += 1
        if apart {
            verdict = .ok
        } else if looks >= times.count {
            verdict = .blank
        }
        return verdict
    }

    /// A look of one colour taken while a scene that reads sound heard none: it is not counted,
    /// and the next look comes `silentLookDelay` seconds of playing later. The verdict stays
    /// what it was (a scene that reads sound is never `blank` from silent looks alone, and so
    /// never leads to another engine from them).
    /// `waitingForSound` false: the look was put off for another reason that has to do with
    /// sound (the host had not yet said whether the scene reads it).
    public mutating func skipSilentLook(waitingForSound: Bool = true) {
        guard verdict == .unchecked else { return }
        silentLooks += 1
        postponed += waitingForSound ? Self.silentLookDelay : Self.unknownLookDelay
        waitsForSound = waitingForSound
    }

    /// The same for a list of colours (the pixels of a small frame, or a test). A look without
    /// points (the frame could not be read) changes nothing.
    @discardableResult
    public mutating func look(_ points: [PicturePoint]) -> PictureVerdict {
        guard let first = points.first else { return verdict }
        var low = first, high = first
        for point in points {
            low = PicturePoint(red: min(low.red, point.red), green: min(low.green, point.green), blue: min(low.blue, point.blue))
            high = PicturePoint(red: max(high.red, point.red), green: max(high.green, point.green), blue: max(high.blue, point.blue))
        }
        return look(lowest: low, highest: high)
    }

    /// The words in a note of `renderer.notes` that say a scene's picture is blank ("... the
    /// engine wm draws nothing: ..."): the menu and `driftglassctl` find the note by them.
    public static let blankNoteMark = "draws nothing"
    /// How the note begins that says the frames of an engine cannot be looked at, so that the
    /// picture stays `unchecked` for as long as this host runs.
    public static let unreadableNote = "the frames of this scene cannot be read, so its picture is not checked"

    /// A colour as the status writes it: "r g b" with components 0 to 255.
    public static func text(_ colour: PicturePoint) -> String {
        "\(colour.red) \(colour.green) \(colour.blue)"
    }
}

/// What is known about one engine whose picture was found blank, for the choice between
/// engines that all draw nothing.
public struct BlankEngine: Equatable, Sendable {
    public var engine: String
    public var defects: SceneDefects
    /// The flat colour, as `PictureCheck.text` writes it.
    public var colour: String

    public init(engine: String, defects: SceneDefects, colour: String) {
        self.engine = engine
        self.defects = defects
        self.colour = colour
    }

    /// Of engines that all draw nothing, the one that stays: the one with the better load
    /// report (fewer issues, then fewer unresolved files); on a tie the one that was looked at
    /// first, which is the one the order of preference (or an earlier comparison) put first.
    public static func best(of found: [BlankEngine]) -> BlankEngine? {
        var best: BlankEngine?
        for entry in found {
            if let current = best {
                if entry.defects.isFewer(than: current.defects) { best = entry }
            } else {
                best = entry
            }
        }
        return best
    }
}
