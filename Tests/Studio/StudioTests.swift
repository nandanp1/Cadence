import AppKit
import XCTest
@testable import Cadence

@MainActor final class StudioTests: XCTestCase {
    func testPreferencesRoundTripAcrossDisplaysAndPresets() throws {
        let key = "cadence.tests." + UUID().uuidString
        let suite = try XCTUnwrap(UserDefaults(suiteName:key))
        defer { suite.removePersistentDomain(forName:key) }
        var prefs = StudioPreferences()
        prefs.style = .conversation
        prefs.options.fontFamily = "Georgia"
        prefs.options.edgePreset = .aurora
        prefs.options.cards = 0.42
        prefs.profiles["screen-a"] = DisplayProfile(style:.conversation,options:prefs.options,backdrop:.wallpaper,clock:true)
        prefs.profiles["screen-b"] = DisplayProfile(style:.maps,options:StudioOptions(),backdrop:.artwork)
        prefs.looks = [SavedLook(name:"Late shift",style:.conversation,options:prefs.options)]
        prefs.timingOffset = -760
        prefs.favorites = [.maps,.conversation]
        prefs.save(suite)
        let restored = StudioPreferences.load(suite)
        XCTAssertEqual(restored.options,prefs.options)
        XCTAssertEqual(restored.timingOffset,-760)
        XCTAssertEqual(restored.profiles,prefs.profiles)
        XCTAssertEqual(restored.favorites,prefs.favorites)
        XCTAssertEqual(restored.looks.first?.name,"Late shift")
        suite.set(Data("corrupt".utf8),forKey:StudioPreferences.key)
        XCTAssertEqual(StudioPreferences.load(suite).style,.fisheyeVisual)
    }

    func testDesktopPanelIsClickThroughAndNonactivating() async throws {
        guard let screen = NSScreen.screens.first else { throw XCTSkip("Requires a window server") }
        let key = "cadence.tests." + UUID().uuidString
        let suite = try XCTUnwrap(UserDefaults(suiteName:key))
        defer { suite.removePersistentDomain(forName:key) }
        let model = StudioModel(defaults:suite)
        model.selectDisplay(screen.cadenceID)
        model.prefs.hidePaused = false
        model.prefs.options.lightingOnly = true
        model.present(immersive:false)
        defer { model.removePresentation(screen.cadenceID) }
        let panel = try XCTUnwrap(model.panels[screen.cadenceID])
        XCTAssertTrue(panel.ignoresMouseEvents)
        XCTAssertFalse(panel.canBecomeKey)
        XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel))
        XCTAssertEqual(panel.frame,screen.frame)
        XCTAssertEqual(model.prefs.profiles[screen.cadenceID]?.options.lightingOnly,true)
        model.prefs.hidePaused = true
        model.present(immersive:true)
        XCTAssertTrue(panel.immersive)
        model.refreshVisibility(playing:false)
        XCTAssertFalse(panel.isVisible)
        model.refreshVisibility(playing:true)
        XCTAssertTrue(panel.isVisible)
    }

    func testAlbumEdgePaletteDoesNotRecolorLyricInk() throws {
        let key = "cadence.tests." + UUID().uuidString
        let suite = try XCTUnwrap(UserDefaults(suiteName:key))
        defer { suite.removePersistentDomain(forName:key) }
        let model = StudioModel(defaults:suite)
        model.palette = ("#A1B2C3","#314253")
        var options = StudioOptions()
        options.edgePreset = .albumAdaptive
        let output = model.resolved(options)
        XCTAssertEqual(output.albumAccentHex,"#314253")
        XCTAssertEqual(output.highlightHex,options.highlightHex)
        options.adaptivePalette = true
        XCTAssertEqual(model.resolved(options).highlightHex,"#314253")
    }

    func testSemanticRoutingAndDeterministicLensPose() throws {
        XCTAssertEqual(LyricMotif.classify("Meet me on the highway"),.route)
        XCTAssertEqual(LyricMotif.classify("Can you call me?"),.phone)
        XCTAssertEqual(LyricMotif.classify("I am here"),.none)
        let words = [LyricWord(text:"I",start:0,end:0.21),LyricWord(text:"glow",start:0.21,end:2.6)]
        let pose = ReelPose(1,words:words,at:0.29,motion:1,tempo:1)
        _ = ReelPose(1,words:words,at:2,motion:1,tempo:1)
        XCTAssertEqual(pose,ReelPose(1,words:words,at:0.29,motion:1,tempo:1))
        XCTAssertNotEqual(pose,ReelPose(1,words:words,at:0.34,motion:1,tempo:1))
    }
}
