#if DEBUG
import AppKit
import AVFoundation
import ImageIO
import os
@preconcurrency import ScreenCaptureKit
import UniformTypeIdentifiers

private final class CaptureStatus: NSObject, SCRecordingOutputDelegate, @unchecked Sendable {
    enum Value { case recording, finished, failed(String) }
    let state = OSAllocatedUnfairLock(initialState: Value.recording)

    func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) {
        state.withLock { $0 = .finished }
    }
    func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: any Error) {
        state.withLock { $0 = .failed(error.localizedDescription) }
    }
}

@MainActor enum SessionCapture {
    private static var started = false

    /// Opt-in QA entry point. It selects this process's real studio window by its window number.
    static func runIfRequested(_ model: StudioModel) async {
        guard let path = ProcessInfo.processInfo.environment["CADENCE_CAPTURE_DIR"], !path.isEmpty, !started else { return }
        started = true
        let directory = URL(fileURLWithPath: path, isDirectory: true)
        do {
            try await capture(model, in: directory)
            try Data("complete\n".utf8).write(to: directory.appending(path: "capture.status"))
        } catch {
            try? Data(error.localizedDescription.utf8).write(to: directory.appending(path: "capture.error"))
        }
        NSApp.terminate(nil)
    }

    private static func capture(_ model: StudioModel, in directory: URL) async throws {
        model.section = .studio
        model.sheet = nil
        model.inspector = false
        model.prefs.options = StudioOptions()
        model.prefs.configured = true
        model.style(.fisheyeVisual)
        if model.playback.source != .demo { model.playback.selectDemo() }
        model.playback.setMuted(true)
        let readyDeadline = ContinuousClock.now.advanced(by: .seconds(12))
        while model.document.words.isEmpty || NSApp.windows.allSatisfy({ !$0.isVisible || $0.frame.width < 800 }) {
            guard ContinuousClock.now < readyDeadline else { throw CaptureIssue("The studio window or bundled demo score did not become ready.") }
            try await Task.sleep(for: .milliseconds(120))
        }
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.frame.width >= 800 && !($0 is NSPanel) }) else {
            throw CaptureIssue("Cadence's studio window is unavailable.")
        }
        model.sheet = nil
        let content = try await SCShareableContent.currentProcess
        let myPID = ProcessInfo.processInfo.processIdentifier
        guard let target = content.windows.first(where: { $0.windowID == CGWindowID(window.windowNumber) && $0.owningApplication?.processID == myPID }) else {
            throw CaptureIssue("ScreenCaptureKit could not find Cadence's own studio window.")
        }
        let filter = SCContentFilter(desktopIndependentWindow: target)
        let configuration = SCStreamConfiguration()
        let scale = min(1.5, 1800 / max(1, target.frame.width))
        configuration.width = max(2, Int(target.frame.width * scale / 2) * 2)
        configuration.height = max(2, Int(target.frame.height * scale / 2) * 2)
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        configuration.ignoreShadowsSingleWindow = true
        configuration.includeChildWindows = false
        configuration.showsCursor = false
        configuration.capturesAudio = false
        let status = CaptureStatus()
        let recording = SCRecordingOutputConfiguration()
        recording.outputURL = directory.appending(path: "studio-demo.mp4")
        recording.outputFileType = .mp4
        recording.videoCodecType = .h264
        let output = SCRecordingOutput(configuration: recording, delegate: status)
        let stream = SCStream(filter: filter, configuration: configuration, delegate: nil)
        try stream.addRecordingOutput(output)
        model.playback.seek(to: 1.32)
        if !model.playback.isPlaying { model.playback.toggle() }
        try await Task.sleep(for: .milliseconds(180))
        try await stream.startCapture()
        let audioStart = max(0, model.playback.position() - max(0, output.recordedDuration.seconds))
        try Data(String(format: "%.4f", audioStart).utf8).write(to: directory.appending(path: "demo-audio-start"))
        do {
            let start = ContinuousClock.now
            try await ContinuousClock().sleep(until: start.advanced(by: .seconds(1.25)))
            try await screenshot(filter, configuration, to: directory.appending(path: "studio.png"))
            try await ContinuousClock().sleep(until: start.advanced(by: .seconds(5.5)))
            model.style(.conversation)
            try await ContinuousClock().sleep(until: start.advanced(by: .seconds(10.6)))
            try await screenshot(filter, configuration, to: directory.appending(path: "conversation.png"))
            try await ContinuousClock().sleep(until: start.advanced(by: .seconds(12.5)))
            try await stream.stopCapture()
        } catch {
            try? await stream.stopCapture()
            throw error
        }
        let deadline = ContinuousClock.now.advanced(by: .seconds(12))
        while ContinuousClock.now < deadline {
            switch status.state.withLock({ $0 }) {
            case .finished: return
            case .failed(let message): throw CaptureIssue(message)
            case .recording: try await Task.sleep(for: .milliseconds(100))
            }
        }
        throw CaptureIssue("The studio recording did not finalize.")
    }

    private static func screenshot(_ filter: SCContentFilter, _ configuration: SCStreamConfiguration, to url: URL) async throws {
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw CaptureIssue("The screenshot could not be written.")
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw CaptureIssue("The screenshot did not finish writing.") }
    }

    private struct CaptureIssue: LocalizedError {
        var message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }
}
#endif
