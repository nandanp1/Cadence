import AppKit
import SwiftUI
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

    private func presentationFixture() throws -> (StudioModel, NSScreen) {
        guard let screen = NSScreen.screens.first else { throw XCTSkip("Requires a window server") }
        let key = "cadence.tests." + UUID().uuidString
        let suite = try XCTUnwrap(UserDefaults(suiteName: key))
        let folder = FileManager.default.temporaryDirectory.appending(path: key)
        let model = StudioModel(defaults: suite, playbackController: PlaybackController(defaults: suite, startDemo: false),
                                lyricsService: LyricsService(storeURL: folder.appending(path: "scores.sqlite")))
        model.selectDisplay(screen.cadenceID)
        addTeardownBlock { @MainActor in
            for id in Array(model.presented) { model.removePresentation(id) }
            suite.removePersistentDomain(forName: key)
            try FileManager.default.removeItem(at: folder)
        }
        return (model, screen)
    }

    func testDesktopPanelIsClickThroughAndNonactivating() throws {
        let (model, screen) = try presentationFixture()
        model.prefs.hidePaused = true
        model.prefs.options.lightingOnly = true
        model.present(immersive:false)
        defer { model.removePresentation(screen.cadenceID) }
        let panel = try XCTUnwrap(model.panels[screen.cadenceID])
        XCTAssertTrue(panel.ignoresMouseEvents)
        XCTAssertFalse(panel.canBecomeKey)
        XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel))
        XCTAssertTrue(panel.collectionBehavior.contains(.canJoinAllSpaces))
        XCTAssertFalse(panel.collectionBehavior.contains(.fullScreenPrimary))
        XCTAssertFalse(panel.isOpaque)
        XCTAssertEqual(panel.frame,screen.frame)
        XCTAssertEqual(model.prefs.profiles[screen.cadenceID]?.options.lightingOnly,true)
        XCTAssertFalse(panel.immersive)
        model.refreshVisibility(playing:false)
        XCTAssertFalse(panel.isVisible)
        model.refreshVisibility(playing:true)
        XCTAssertTrue(panel.isVisible)
    }

    func testImmersiveUsesAnOpaqueKeyboardWindowOnTheSelectedDisplay() throws {
        let (model, screen) = try presentationFixture()
        model.prefs.backdrop = .wallpaper
        model.prefs.options.backgroundOpacity = 0
        model.prefs.alwaysOnTop = true
        model.prefs.hidePaused = true
        let window = try XCTUnwrap(model.preparePresentation(on: screen, immersive: true) as? ImmersiveWindow)
        XCTAssertTrue(window.immersive)
        XCTAssertTrue(window.canBecomeKey)
        XCTAssertFalse(window.ignoresMouseEvents)
        XCTAssertTrue(window.isOpaque)
        XCTAssertEqual(window.backgroundColor, .black)
        XCTAssertEqual(window.level, .normal)
        XCTAssertTrue(window.collectionBehavior.contains(.fullScreenPrimary))
        XCTAssertFalse(window.collectionBehavior.contains(.fullScreenAuxiliary))
        XCTAssertFalse(window.collectionBehavior.contains(.canJoinAllSpaces))
        XCTAssertFalse(window.styleMask.contains(.nonactivatingPanel))
        XCTAssertTrue(screen.frame.contains(NSPoint(x: window.frame.midX, y: window.frame.midY)))
        let host = try XCTUnwrap(window.contentView as? NSHostingView<PresentationView>)
        XCTAssertEqual(host.rootView.options.backgroundOpacity, 1)
        let presentation = window.window(window, willUseFullScreenPresentationOptions: [])
        XCTAssertTrue(presentation.contains([.fullScreen, .autoHideMenuBar, .autoHideDock]))
        XCTAssertEqual(model.prefs.backdrop, .wallpaper)
        XCTAssertEqual(model.prefs.options.backgroundOpacity, 0)

        // Use the production window behind other apps. The full-screen transition
        // itself is exercised by the interactive QA run on the build Mac.
        window.orderBack(nil)
        XCTAssertTrue(window.isVisible)
        model.refreshVisibility(playing: false)
        XCTAssertTrue(window.isVisible, "A paused song should leave the immersive controls accessible.")
        model.prefs.style = .conversation
        let reapplied = model.preparePresentation(on: screen, immersive: true)
        XCTAssertTrue(window === reapplied)
        XCTAssertEqual(model.presented, [screen.cadenceID])
        XCTAssertEqual(model.prefs.profiles[screen.cadenceID]?.style, .conversation)
    }

    func testEscapeAndSystemFullscreenExitReleaseThePresentation() throws {
        let (model, screen) = try presentationFixture()
        let id = screen.cadenceID
        let first = try XCTUnwrap(model.preparePresentation(on: screen, immersive: true) as? ImmersiveWindow)
        first.cancelOperation(nil)
        XCTAssertNil(model.panels[id])
        XCTAssertFalse(model.presented.contains(id))

        let second = try XCTUnwrap(model.preparePresentation(on: screen, immersive: true) as? ImmersiveWindow)
        XCTAssertFalse(first === second)
        let event = Notification(name: NSWindow.didExitFullScreenNotification, object: second)
        second.delegate?.windowDidExitFullScreen?(event)
        XCTAssertNil(model.panels[id])
        XCTAssertFalse(model.presented.contains(id))
        XCTAssertFalse(second.isVisible)
    }

    func testSwitchingToDesktopReplacesTheImmersiveWindowAndIgnoresItsLateClose() throws {
        let (model, screen) = try presentationFixture()
        let id = screen.cadenceID
        let immersive = try XCTUnwrap(model.preparePresentation(on: screen, immersive: true) as? ImmersiveWindow)
        // AppKit can deliver the final Space-exit callback after another mode
        // has already registered a replacement for the same display.
        immersive.windowWillExitFullScreen(Notification(name: NSWindow.willExitFullScreenNotification, object: immersive))
        let desktop = model.preparePresentation(on: screen, immersive: false)
        XCTAssertFalse(immersive === desktop)
        XCTAssertTrue(desktop.ignoresMouseEvents)
        let host = try XCTUnwrap(desktop.contentView as? NSHostingView<PresentationView>)
        XCTAssertEqual(host.rootView.options.backgroundOpacity, 0)
        immersive.windowDidExitFullScreen(Notification(name: NSWindow.didExitFullScreenNotification, object: immersive))
        XCTAssertTrue(model.panels[id] === desktop)
        XCTAssertTrue(model.retiringImmersive.isEmpty)
        XCTAssertEqual(model.presented, [id])
        model.removePresentation(id)
        XCTAssertNil(model.panels[id])
        XCTAssertTrue(model.presented.isEmpty)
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
