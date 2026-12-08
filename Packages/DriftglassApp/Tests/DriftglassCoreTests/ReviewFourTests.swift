import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import DriftglassCore

// Regression tests for the findings of the review of increment 4 (app side).

@Suite @MainActor struct ReviewFourOptionTests {
    /// A web page and a video that no display shows: the options the agent never takes for their
    /// kind are disabled with the reason, and a change is refused instead of being saved with
    /// the promise «применится, когда обои будут показаны».
    @Test func optionsAKindNeverTakesAreDisabledWhileNothingShowsIt() async throws {
        let fixture = try await fourFixture()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        let page = try fixture.world.webItem("sources/400")
        _ = fixture.world.service.importPaths([page.path])
        await model.execute(.reloadLibraryQuietly)

        // The web page, not showing anywhere.
        await model.execute(.showSettings(itemID: "400"))
        var playback = try #require(model.settingsView?.playback)
        for name in [OptionName.rate, .scaling, .background] {
            #expect(playback.row(name)?.enabled == false && playback.row(name)?.reason == Text.optionNotTaken(name, kind: .web), "\(name)")
        }
        #expect(playback.row(.volume)?.enabled == true && playback.row(.flip)?.enabled == true && playback.row(.fps)?.enabled == true)
        #expect(playback.notes.contains(Text.optionsNotOffered([.rate, .scaling, .background], kind: .web)))
        for (name, value) in [(OptionName.rate, PropertyValue.number(2)), (.scaling, .string("fit")), (.background, .string("1 0 0"))] {
            await model.execute(.setOption(itemID: "400", name: name, value: value))
            #expect(model.message?.isError == true && model.message?.text == Text.optionNotTaken(name, kind: .web), "\(name)")
        }
        #expect(try fixture.world.service.savedSettings(key: "400").options.isEmpty, "nothing that would be ignored is saved")
        // What the page does take is still saved for later.
        await model.execute(.setOption(itemID: "400", name: .fps, value: .number(20)))
        #expect(model.message?.isError == false && model.message?.text == Text.optionApplied(.fps, "20 кадр/с", displays: 0, reloaded: false))
        #expect(try fixture.world.service.savedSettings(key: "400").options == OptionValues(fps: 20))

        // The video, not showing anywhere: no frame-rate limit; everything else is open.
        await model.execute(.showSettings(itemID: "300"))
        playback = try #require(model.settingsView?.playback)
        #expect(playback.row(.fps)?.enabled == false && playback.row(.fps)?.reason == Text.optionNotTaken(.fps, kind: .video))
        #expect(playback.row(.rate)?.enabled == true && playback.row(.scaling)?.enabled == true && playback.row(.volume)?.enabled == true)
        await model.execute(.setOption(itemID: "300", name: .fps, value: .number(60)))
        #expect(model.message?.isError == true && model.message?.text == Text.optionNotTaken(.fps, kind: .video))
        #expect(try fixture.world.service.savedSettings(key: "300").options.isEmpty)
        #expect(fixture.agent.lines(named: "set-options").isEmpty)

        // A scene that does not show: nothing is known in advance, every row stays open.
        await model.execute(.showSettings(itemID: "200"))
        playback = try #require(model.settingsView?.playback)
        #expect(playback.rows.filter { $0.name != .background }.allSatisfy { $0.enabled })

        // Once a wallpaper shows, what the agent reports decides, as before.
        fixture.agent.optionSupport["300"] = [.fps: .live]
        await model.execute(.apply(itemID: "300", display: nil))
        await model.execute(.showSettings(itemID: "300"))
        #expect(model.settingsView?.playback.row(.fps)?.enabled == true)
    }

    @Test func theTableOfWhatAKindNeverTakesFollowsTheAgentsDocumentation() {
        #expect(OptionName.allCases.filter { OptionSupport.knownNone($0, kind: .web) } == [.rate, .scaling, .background, .filter, .filterStrength, .parallax, .position, .panX, .panY, .zoom])
        #expect(OptionName.allCases.filter { OptionSupport.knownNone($0, kind: .video) } == [.fps, .parallax, .audio])
        for kind in [ItemKind.scene, .application, .preset, .unknown] {
            #expect(OptionName.allCases.allSatisfy { !OptionSupport.knownNone($0, kind: kind) }, "\(kind)")
        }
    }
}

@Suite struct ReviewFourPresentationTests {
    @Test func thePlaceInAPlaylistIsWordedInOnePlace() {
        #expect(Text.playlistPosition(index: 2, count: 12) == "3 из 12")
        #expect(Text.playlistPosition(index: -1, count: 4) == "1 из 4" && Text.playlistPosition(index: 9, count: 4) == "4 из 4")
        let status = PlaylistStatus(name: "Вечер", count: 12, index: 2)
        #expect(Text.playlistLine(status, inLibrary: true).contains(" · 3 из 12"))
    }

    @Test func nextAndPreviousSayWhyTheyCannotAct() {
        var display = DisplayInfo(id: 1, name: "D", pointWidth: nil, pointHeight: nil, playing: true, pauseReasons: [], wallpaper: nil, error: nil)
        #expect(DisplayPresentation.playlistStepsBlocked(display, busy: false) == Text.playlistButtonsNeedPlaylist)
        var status = PlaylistStatus(name: "Вечер", count: 1, index: 0)
        display.playlist = status
        #expect(DisplayPresentation.playlistStepsBlocked(display, busy: false) == Text.playlistStepsOneItem)
        status.count = 3
        display.playlist = status
        #expect(DisplayPresentation.playlistStepsBlocked(display, busy: false) == nil)
        #expect(DisplayPresentation.playlistStepsBlocked(display, busy: true) == Text.playlistStepsBusy)
    }
}

@Suite struct ReviewFourWorkshopTests {
    @Test func anAddressWithMoreThanOneIdIsNoItemPage() throws {
        let site = WorkshopSite()
        let twice = try #require(URL(string: "https://steamcommunity.com/sharedfiles/filedetails/?id=3790371777&id=3799142774"))
        #expect(site.classify(twice) == .outside(.otherPage))
        let same = try #require(URL(string: "https://steamcommunity.com/sharedfiles/filedetails/?id=3790371777&id=3790371777"))
        #expect(site.classify(same) == .outside(.otherPage))
        let once = try #require(URL(string: "https://steamcommunity.com/sharedfiles/filedetails/?id=3790371777&searchtext=sea"))
        #expect(site.classify(once) == .item(id: "3790371777"))
    }

    /// The rule list blocks a first path segment on the page host that carries a percent escape,
    /// so `/%6Cogin/…` does not slip past the literal sign-in rules.
    @Test func theRuleListBlocksAnEscapedFirstSegmentOnThePageHost() throws {
        for site in [WorkshopSite(), WorkshopSite(scheme: "dgws")] {
            let filters = site.contentRules.compactMap { ($0["trigger"] as? [String: Any])?["url-filter"] as? String }
            let actions = site.contentRules.compactMap { ($0["action"] as? [String: Any])?["type"] as? String }
            let escaped = "^\(site.scheme)://steamcommunity\\.com/[^/?#]*%"
            let index = try #require(filters.firstIndex(of: escaped))
            #expect(actions[index] == "block")
            // After the rule that lets the page host through, or it would be undone.
            let allowed = try #require(filters.firstIndex(of: "^\(site.scheme)://steamcommunity\\.com/"))
            #expect(index > allowed)
            // The pattern means what it says (NSRegularExpression reads the same subset).
            let expression = try NSRegularExpression(pattern: escaped, options: [.caseInsensitive])
            func blocks(_ address: String) -> Bool {
                expression.firstMatch(in: address, range: NSRange(address.startIndex..., in: address)) != nil
            }
            let base = "\(site.scheme)://steamcommunity.com"
            #expect(blocks(base + "/%6Cogin/fetchpct") && blocks(base + "/l%6Fgin/") && blocks(base + "/%4C%4F%47%49%4E"))
            #expect(!blocks(base + "/sharedfiles/filedetails/?id=1&searchtext=%D0%BC%D0%BE%D1%80%D0%B5"))
            #expect(!blocks(base + "/app/431960/workshop/") && !blocks(base + "/public/css/a%20b.css"))
        }
    }
}

/// A GIF of `frames` frames of `width` x `height` pixels of one colour, written with a real LZW
/// stream (the encoding of the simple encoder `gif.h`, computed for a run of one colour, so that
/// the file is small and nothing has to be drawn): ImageIO reports the size of every frame only
/// when the data are really there.
func writeUniformGIF(to url: URL, width: Int, height: Int, frames: Int = 2) throws {
    var bytes: [UInt8] = Array("GIF89a".utf8)
    func short(_ value: Int) { bytes += [UInt8(value & 0xff), UInt8((value >> 8) & 0xff)] }
    short(width)
    short(height)
    bytes += [0x80, 0x00, 0x00, 0x20, 0x60, 0xc0, 0xff, 0xff, 0xff] // two colours, the first one blue
    let minimumCodeSize = 2, clear = 4, end = 5
    for _ in 0..<frames {
        bytes += [0x21, 0xf9, 0x04, 0x00, 0x0a, 0x00, 0x00, 0x00, 0x2c] // 0,1 s, then the frame
        short(0)
        short(0)
        short(width)
        short(height)
        bytes += [0x00, UInt8(minimumCodeSize)]
        var data: [UInt8] = []
        var accumulator = 0, bits = 0
        func write(_ code: Int, _ size: Int) {
            accumulator |= code << bits
            bits += size
            while bits >= 8 {
                data.append(UInt8(accumulator & 0xff))
                accumulator >>= 8
                bits -= 8
            }
        }
        var codeSize = minimumCodeSize + 1, maxCode = clear + 1
        write(clear, codeSize)
        // The table holds runs of colour 0 of 2 to `known` pixels, as codes 6, 7, ...
        var known = 1, left = width * height
        while true {
            let run = min(known, left)
            let code = run == 1 ? 0 : clear + 2 + run - 2
            left -= run
            if left == 0 {
                write(code, codeSize)
                write(clear, codeSize)
                write(end, minimumCodeSize + 1)
                break
            }
            write(code, codeSize)
            maxCode += 1
            known = run + 1
            if maxCode >= 1 << codeSize { codeSize += 1 }
            if maxCode == 4095 {
                write(clear, codeSize)
                codeSize = minimumCodeSize + 1
                maxCode = clear + 1
                known = 1
            }
        }
        if bits > 0 { data.append(UInt8(accumulator & 0xff)) }
        var offset = 0
        while offset < data.count {
            let count = min(255, data.count - offset)
            bytes.append(UInt8(count))
            bytes += data[offset..<(offset + count)]
            offset += count
        }
        bytes.append(0x00)
    }
    bytes.append(0x3b)
    try Data(bytes).write(to: url)
}

@Suite struct ReviewFourPreviewTests {
    @Test func aGIFWithHugeFramesIsNeverDecoded() throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        // The writer makes GIFs ImageIO reads: a small one plays as before.
        let small = sandbox.root.appendingPathComponent("small.gif")
        try writeUniformGIF(to: small, width: 64, height: 48)
        let played = try #require(AnimatedPreview.decode(path: small.path))
        #expect(played.frames.count == 2 && played.frames[0].width == 64 && played.frames[0].height == 48)
        #expect(PreviewDecoding.thumbnail(path: small.path, maxPixelSize: 32)?.width == 32)

        // One pixel column over the bound (a regression would cost about 66 MB here, not the
        // 774 MB of the reviewer's 8000 x 8000 file). The file is a few kilobytes.
        let file = sandbox.root.appendingPathComponent("preview.gif")
        try writeUniformGIF(to: file, width: 3841, height: 2160)
        #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int ?? 0 < 64 << 10)
        let source = try #require(CGImageSourceCreateWithURL(file as CFURL, nil))
        #expect(CGImageSourceGetCount(source) == 2)
        for index in 0..<2 {
            let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any])
            #expect(properties[kCGImagePropertyPixelWidth] as? Int == 3841 && properties[kCGImagePropertyPixelHeight] as? Int == 2160)
        }
        #expect(AnimatedPreview.decode(path: file.path) == nil)
        #expect(PreviewDecoding.thumbnail(path: file.path, maxPixelSize: 380) == nil)
        #expect(PreviewDecoding.decodesWhole(path: file.path))

        // The bound itself: a GIF decode holds about 8 bytes per pixel at once.
        #expect(PreviewDecoding.wholeDecodeBytes(type: "com.compuserve.gif", width: 8000, height: 8000) == 8000 * 8000 * 8)
        #expect(!PreviewDecoding.admits(type: "com.compuserve.gif", width: 8000, height: 8000))
        #expect(AnimationLimits().maxSourcePixels == 3840 * 2160 && PreviewDecoding.maxWholePixels == 3840 * 2160)
        #expect(PreviewDecoding.admits(type: "com.compuserve.gif", width: 3840, height: 2160))
        #expect(!PreviewDecoding.admits(type: "com.compuserve.gif", width: 3841, height: 2160))
        #expect(!PreviewDecoding.admits(type: "com.compuserve.gif", width: 0, height: 10) && !PreviewDecoding.admits(type: "com.compuserve.gif", width: Int.max, height: 2))
        #expect(AnimationPlan.make(sourceFrames: 2, sourceWidth: 3840, sourceHeight: 2160) != nil)
        #expect(AnimationPlan.make(sourceFrames: 2, sourceWidth: 3840, sourceHeight: 2161) == nil)
        #expect(AnimationPlan.make(sourceFrames: 2, sourceWidth: 8000, sourceHeight: 8000) == nil)
        var loose = AnimationLimits()
        loose.maxSourcePixels = 8000 * 8000
        #expect(AnimationPlan.make(sourceFrames: 2, sourceWidth: 8000, sourceHeight: 8000, limits: loose) != nil)
    }

    @Test func picturesThatImageIOReadsInStripsHaveNoSuchBound() throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        // Measured on this Mac (8000 x 8000 to a 380-pixel thumbnail): JPEG 8 MB, PNG 15 MB,
        // HEIC 13 MB, and 4000 x 4000 TIFF and BMP 6 MB at the peak; a 4000 x 4000 GIF 133 MB.
        for type in ["public.jpeg", "public.png", "public.heic", "public.tiff", "com.microsoft.bmp"] {
            #expect(PreviewDecoding.wholeDecodeBytes(type: type, width: 8000, height: 8000) == 0, "\(type)")
            #expect(PreviewDecoding.admits(type: type, width: 20000, height: 20000), "\(type)")
        }
        // A type that was not measured is treated like a GIF.
        #expect(!PreviewDecoding.admits(type: "org.webmproject.webp", width: 8000, height: 8000))
        #expect(PreviewDecoding.admits(type: "org.webmproject.webp", width: 1920, height: 1080))
        // The bound is a parameter: a small PNG is read under a bound a small GIF does not meet.
        let png = sandbox.root.appendingPathComponent("preview.png")
        let gif = sandbox.root.appendingPathComponent("preview.gif")
        try writeTestGIF(to: gif, frames: 1, width: 64, height: 64, delay: 0.1)
        guard let destination = CGImageDestinationCreateWithURL(png as CFURL, "public.png" as CFString, 1, nil),
              let context = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let image = context.makeImage() else {
            Issue.record("could not make a PNG")
            return
        }
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        #expect(PreviewDecoding.thumbnail(path: png.path, maxPixelSize: 32, maxWholePixels: 16)?.width == 32)
        #expect(PreviewDecoding.thumbnail(path: gif.path, maxPixelSize: 32, maxWholePixels: 16) == nil)
        #expect(PreviewDecoding.thumbnail(path: gif.path, maxPixelSize: 32)?.width == 32)
        #expect(PreviewDecoding.decodesWhole(path: gif.path) && !PreviewDecoding.decodesWhole(path: png.path))
        // A file over the size bound is not opened at all.
        #expect(PreviewDecoding.thumbnail(path: png.path, maxPixelSize: 32, maxFileBytes: 10) == nil)
    }

    @Test func theVideoFrameCacheCountsOnlyItsOwnFilesAndClearsOldDrafts() throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        var cache = VideoFrameCache(directory: sandbox.root.appendingPathComponent("cache/video-frames", isDirectory: true))
        try FileManager.default.createDirectory(at: cache.directory, withIntermediateDirectories: true)
        let manager = FileManager.default
        func put(_ name: String, bytes: Int, age: Double) throws {
            let file = cache.directory.appendingPathComponent(name)
            try Data(repeating: 1, count: bytes).write(to: file)
            try manager.setAttributes([.modificationDate: Date().addingTimeInterval(-age)], ofItemAtPath: file.path)
        }
        try put("0000000000000001-10-1.jpg", bytes: 1000, age: 400)
        try put("0000000000000002-10-2.jpg", bytes: 1000, age: 300)
        // Not of this cache: another JPEG, a name that only looks like one, a text file.
        try put("holiday.jpg", bytes: 5000, age: 1000)
        try put("000000000000000g-10-2.jpg", bytes: 5000, age: 1000)
        try put("notes.txt", bytes: 5000, age: 1000)
        // Drafts: one a crash left an hour ago, one being written now.
        try put(".draft-1B4E28BA-2FA1-11D2-883F-0016D3CCA427.jpg", bytes: 700, age: 3600)
        try put(".draft-9C5B94B1-35AD-49BB-B118-8E8FC24ABF80.jpg", bytes: 700, age: 1)
        #expect(VideoFrameCache.isFrameName("0000000000000001-10-1.jpg") && VideoFrameCache.isFrameName("abcdef0123456789-0-0.jpg"))
        #expect(!VideoFrameCache.isFrameName("holiday.jpg") && !VideoFrameCache.isFrameName("000000000000000g-10-2.jpg")
            && !VideoFrameCache.isFrameName("0000000000000001-10-1.jpeg") && !VideoFrameCache.isFrameName("0000000000000001--1.jpg"))
        cache.maximumBytes = 1500
        cache.evict()
        let left = try manager.contentsOfDirectory(atPath: cache.directory.path).sorted()
        #expect(left == [".draft-9C5B94B1-35AD-49BB-B118-8E8FC24ABF80.jpg", "0000000000000002-10-2.jpg", "000000000000000g-10-2.jpg", "holiday.jpg", "notes.txt"])
    }
}
