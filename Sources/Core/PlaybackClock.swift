import Foundation

/// Samples carry the monotonic time at which the provider observed its position.
struct PlaybackClock: Sendable {
    private(set) var trackID: String?
    private(set) var playing = false
    private(set) var duration: Double = 0
    private(set) var lastDrift: Double = 0
    private var anchorTime: Double = 0
    private var anchorPosition: Double = 0
    private var correction: Double = 0
    private var correctionWindow: Double = 0.5

    @discardableResult
    mutating func update(trackID: String, position: Double, duration: Double, playing: Bool,
                         seek: Bool = false, at now: Double = ProcessInfo.processInfo.systemUptime) -> Bool {
        guard position.isFinite, now.isFinite, duration.isFinite, duration >= 0,
              self.trackID == nil || now >= anchorTime else { return false }
        let reported = max(0, duration > 0 ? min(position, duration) : position)
        let predicted = self.position(at: now)
        let drift = reported - predicted
        let trackChanged = self.trackID != trackID
        lastDrift = trackChanged ? 0 : drift
        let discontinuity = trackChanged || seek || abs(drift) >= 0.8 || !self.playing || !playing
        anchorPosition = discontinuity ? reported : predicted
        correction = discontinuity ? 0 : drift
        // Linear slew bounds the correction velocity and cannot run time backwards.
        correctionWindow = max(0.48, abs(correction) * 2.6)
        self.trackID = trackID
        self.duration = duration
        self.playing = playing
        anchorTime = now
        return true
    }

    func position(at now: Double = ProcessInfo.processInfo.systemUptime, offsetMS: Double = 0) -> Double {
        let elapsed = playing && now.isFinite ? max(0, now - anchorTime) : 0
        let offset = offsetMS.isFinite ? max(-1000, min(1000, offsetMS)) / 1000 : 0
        let value = anchorPosition + elapsed + correction * min(1, elapsed / correctionWindow) + offset
        return max(0, duration > 0 ? min(duration, value) : value)
    }
}
