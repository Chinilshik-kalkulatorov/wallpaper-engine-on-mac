import Foundation
import Testing
@testable import LibraryKit

// Schema 8 (round 2 of 1.0.0): «Применить ко всем» with a check box per shared option, and the
// defaults for new wallpapers (`meta` `defaults.options`). Also the playback options of round 2.

@Suite struct DefaultOptionsTests {
    @Test func theOptionsOfRoundTwoAreStoredAndChecked() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        try addRows(store, ["a"])
        var settings = try store.settings(key: "a")
        settings.options = PlaybackOptions(scaling: "free", audio: false, position: 30, panX: 0, panY: 100, zoom: 250)
        try store.saveSettings(settings)
        #expect(try makeStore(scratch).settings(key: "a").options == PlaybackOptions(scaling: "free", audio: false, position: 30, panX: 0, panY: 100, zoom: 250))
        #expect(try store.keysWithSettings() == ["a"])
        #expect(PlaybackOptions.scalings == ["fill", "fit", "stretch", "center", "free"])
        #expect(!PlaybackOptions(audio: true).isEmpty && !PlaybackOptions(zoom: 100).isEmpty && PlaybackOptions().isEmpty)
        for bad in [PlaybackOptions(position: -1), PlaybackOptions(position: 100.5), PlaybackOptions(panX: 101), PlaybackOptions(panY: .nan),
                    PlaybackOptions(zoom: 0), PlaybackOptions(zoom: 1001), PlaybackOptions(zoom: .infinity), PlaybackOptions(scaling: "cover")] {
            settings.options = bad
            #expect(libraryError { try store.saveSettings(settings) }?.kind == "invalid", "\(bad)")
        }
        // A row written before round 2 has none of the new names and reads as before.
        try store.locked { _ = try store.database.run("UPDATE item_settings SET options = '{\"rate\":0.5,\"scaling\":\"fit\"}' WHERE item_key = 'a'") }
        #expect(try store.settings(key: "a").options == PlaybackOptions(rate: 0.5, scaling: "fit"))
        // The block copy of increment 6 leaves the options of round 2 alone.
        let own = PlaybackOptions(rate: 2, background: "0 0 0", fps: 30, audio: false, position: 10, panX: 20, panY: 30, zoom: 40)
        let replaced = own.replacingSharedPart(with: PlaybackOptions(scaling: "stretch", flip: true))
        #expect(replaced == PlaybackOptions(scaling: "stretch", background: "0 0 0", flip: true, fps: 30, audio: false, position: 10, panX: 20, panY: 30, zoom: 40))
    }

    @Test func everySharedOptionHasWallpaperEnginesKey() {
        #expect(SharedOption.allCases.count == 17)
        #expect(Set(SharedOption.allCases.map(\.windowsKey)) == Set(WEPresetJSON.builtInKeys))
        #expect(SharedOption.allCases.filter { !$0.checkedByDefault } == [.rate])
        #expect(SharedOption.scaling.windowsKey == "alignment" && SharedOption.filter.windowsKey == "wcc_v" && SharedOption.filterStrength.windowsKey == "wcc_amt")
    }

    @Test func applyingToAllWritesOnlyTheTickedOptionsAndMakesThemTheDefault() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        try addRows(store, ["a", "b", "c"])
        try store.saveSettings(ItemSettings(itemKey: "a", properties: ["speed": .number(3)], volume: 0.9, networkAllowed: true, muted: true,
                                            options: PlaybackOptions(rate: 2, scaling: "fit", background: "1 1 1", fps: 24, filter: "old", parallax: true), engine: "wm"))
        let source = PlaybackOptions(rate: 0.5, scaling: "stretch", flip: true, filter: "lutx32_dusk", filterStrength: 70, position: 25)
        // Ticked: scaling, position, volume, filter and its strength, parallax (which the source leaves at its default). Not ticked: rate, flip.
        let ticked: Set<SharedOption> = [.scaling, .position, .volume, .filter, .filterStrength, .parallax]
        #expect(try store.applyToAll(ticked, options: source, volume: 0.3) == 3)

        let a = try store.settings(key: "a")
        // His rate, the bars, the frame limit, the properties, the switches and the engine stay; parallax goes back to the default.
        #expect(a.options == PlaybackOptions(rate: 2, scaling: "stretch", background: "1 1 1", fps: 24, filter: "lutx32_dusk", filterStrength: 70, position: 25))
        #expect(a.volume == 0.3 && a.properties == ["speed": .number(3)] && a.networkAllowed && a.muted == true && a.engine == "wm")
        let b = try store.settings(key: "b")
        #expect(b.options == PlaybackOptions(scaling: "stretch", filter: "lutx32_dusk", filterStrength: 70, position: 25) && b.volume == 0.3 && b.muted == nil)
        // The same once more changes nothing.
        #expect(try store.applyToAll(ticked, options: source, volume: 0.3) == 0)

        // What was applied is the default for wallpapers that come later.
        let defaults = try store.defaultOptions()
        #expect(defaults.options == PlaybackOptions(scaling: "stretch", filter: "lutx32_dusk", filterStrength: 70, position: 25) && defaults.volume == 0.3)
        #expect(defaults.names == [.scaling, .position, .volume, .filter, .filterStrength])
        try addRows(store, ["new"])
        #expect(try store.settings(key: "new") == ItemSettings(itemKey: "new"))
        let effective = try store.effectiveSettings(key: "new")
        #expect(effective.options == defaults.options && effective.volume == 0.3 && effective.muted == nil)
        // What he chooses for one wallpaper wins over the default, option by option.
        try store.saveSettings(ItemSettings(itemKey: "new", volume: 0.8, options: PlaybackOptions(scaling: "fill", fps: 60)))
        let chosen = try store.effectiveSettings(key: "new")
        #expect(chosen.volume == 0.8 && chosen.options == PlaybackOptions(scaling: "fill", fps: 60, filter: "lutx32_dusk", filterStrength: 70, position: 25))

        // A second round adds to the defaults; an option applied at its default leaves them.
        #expect(try store.applyToAll([.rate, .filter], options: PlaybackOptions(rate: 1.5), volume: nil) == 4)
        let later = try store.defaultOptions()
        #expect(later.options == PlaybackOptions(rate: 1.5, scaling: "stretch", filterStrength: 70, position: 25) && later.volume == 0.3)
        #expect(try store.settings(key: "a").options.filter == nil && store.settings(key: "a").options.rate == 1.5)
        #expect(try makeStore(scratch).defaultOptions() == later)
    }

    @Test func applyingToASelectionLeavesTheOthersAndTheDefaults() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        try addRows(store, ["a", "b", "c"])
        #expect(try store.applyToAll([.flip, .zoom], options: PlaybackOptions(flip: true, zoom: 150), volume: nil, scope: .selection(["b", "c", "b"])) == 2)
        #expect(try store.settings(key: "a") == ItemSettings(itemKey: "a"))
        #expect(try store.settings(key: "b").options == PlaybackOptions(flip: true, zoom: 150) && store.settings(key: "c").options.zoom == 150)
        #expect(try store.defaultOptions().isEmpty)
        // All or nothing: a key the library does not know, a value out of range.
        #expect(libraryError { try store.applyToAll([.flip], options: PlaybackOptions(flip: false), volume: nil, scope: .selection(["a", "nope"])) }?.kind == "notFound")
        #expect(try store.settings(key: "a") == ItemSettings(itemKey: "a"))
        #expect(libraryError { try store.applyToAll([.zoom], options: PlaybackOptions(zoom: 5000), volume: nil) }?.kind == "invalid")
        #expect(libraryError { try store.applyToAll([.volume], options: PlaybackOptions(), volume: 1.5) }?.kind == "invalid")
        #expect(try store.settings(key: "b").options.zoom == 150 && store.defaultOptions().isEmpty)
        // Nothing ticked: nothing done.
        #expect(try store.applyToAll([], options: PlaybackOptions(flip: false), volume: 0.1) == 0)
        #expect(try store.settings(key: "b").options.flip == true)
        // A value that is not ticked is not looked at, even when it is out of range.
        #expect(try store.applyToAll([.flip], options: PlaybackOptions(flip: false, zoom: 5000), volume: 7, scope: .selection(["b"])) == 1)
    }

    @Test func theDefaultsAreStoredAndBadOnesAreNotKept() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        #expect(try store.defaultOptions() == DefaultOptions() && store.defaultOptions().names.isEmpty)
        let wanted = DefaultOptions(options: PlaybackOptions(scaling: "fill", parallax: false, audio: false), volume: 0.5)
        try store.setDefaultOptions(wanted)
        #expect(try store.defaultOptions() == wanted && wanted.names == [.scaling, .parallax, .audio, .volume])
        #expect(libraryError { try store.setDefaultOptions(DefaultOptions(volume: 2)) }?.kind == "invalid")
        #expect(libraryError { try store.setDefaultOptions(DefaultOptions(options: PlaybackOptions(fps: 30))) }?.kind == "invalid")
        #expect(libraryError { try store.setDefaultOptions(DefaultOptions(options: PlaybackOptions(background: "0 0 0"))) }?.kind == "invalid")
        #expect(libraryError { try store.setDefaultOptions(DefaultOptions(options: PlaybackOptions(rate: 99))) }?.kind == "invalid")
        #expect(try store.defaultOptions() == wanted)
        // A stored text that cannot be read, or holds a value out of range, gives no defaults.
        for text in ["{broken", "[1]", "{\"options\":{\"rate\":99}}", "{\"options\":{\"fps\":30}}", "{\"volume\":\"loud\"}"] {
            try store.locked { try store.setMeta(DefaultOptions.metaKey, text) }
            #expect(try store.defaultOptions() == DefaultOptions(), "\(text)")
        }
        try store.setDefaultOptions(DefaultOptions())
        #expect(try store.locked { try store.meta(DefaultOptions.metaKey) } == "{\"options\":{}}")
    }
}
