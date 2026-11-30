#if DEBUG
import AppKit
import Metal
import os

/// Presentation timestamps come from WindowServer's drawable completion, after composition.
final class WindowFrameProbe: @unchecked Sendable {
    static let shared: WindowFrameProbe? = ProcessInfo.processInfo.environment["CADENCE_PROFILE_FILE"] == nil ? nil : WindowFrameProbe()
    private let times = OSAllocatedUnfairLock(initialState:[String:[Double]]())
    func append(style:String, at stamp:Double) {
        guard stamp > 0 else { return }
        times.withLock { items in if items[style,default:[]].count < 1200 { items[style,default:[]].append(stamp) } }
    }
    private func report() -> String {
        let rows = times.withLock { $0 }
        var report = "# Live window presentation\n\nMeasured with the running Debug studio, visible on the built-in display. Cadence recorded each large preview drawable’s Metal presentedTime. The demo was playing and the default 60 Hz target was selected. The first ten timestamps of each style are excluded for the view change.\n\n| Style | Frame intervals | Frames/s | Median interval | 95th percentile |\n| --- | ---: | ---: | ---: | ---: |\n"
        for name in rows.keys.sorted() {
            let stamps = Array((rows[name] ?? []).sorted().dropFirst(10))
            let intervals = zip(stamps,stamps.dropFirst()).map { ($1-$0)*1000 }.filter { $0>0 }
            guard !intervals.isEmpty else { continue }
            let sorted = intervals.sorted(), mean = intervals.reduce(0,+)/Double(intervals.count)
            report += String(format:"| %@ | %d | %.2f | %.2f ms | %.2f ms |\n", name,intervals.count,1000/mean,sorted[sorted.count/2],sorted[Int(Double(sorted.count-1)*0.95)])
        }
        return report
    }
    @MainActor static func runIfRequested(_ model:StudioModel) async {
        guard let probe = shared, let path = ProcessInfo.processInfo.environment["CADENCE_PROFILE_FILE"] else { return }
        try? await Task.sleep(for: .seconds(1))
        model.prefs.configured = true
        for style in [MotionStyle.fisheyeVisual,.conversation] {
            model.style(style)
            try? await Task.sleep(for: .seconds(5))
        }
        try? probe.report().write(toFile:path,atomically:true,encoding:.utf8)
        let defaults = "studio.cadence.qa." + String(ProcessInfo.processInfo.processIdentifier)
        UserDefaults.standard.removePersistentDomain(forName:defaults)
        NSApp.terminate(nil)
    }
}
#endif
