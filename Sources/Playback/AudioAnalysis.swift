import Accelerate
import AVFoundation
import Foundation

/// Audio-derived features of a local recording, indexed by its playback time.
struct AudioAnalysis: Sendable {
    struct Frame: Sendable {
        var rms: Float
        var bass: Float
        var mid: Float
        var treble: Float
    }

    let step: Double
    let frames: [Frame]
    let onsets: [Double]
    let bpm: Double?

    func energy(at time: Double) -> Double {
        guard !frames.isEmpty, time.isFinite, time >= 0, step > 0 else { return 0 }
        let index = min(Double(frames.count - 1), time / step)
        let i = Int(index)
        let a = Double(frames[i].rms)
        let b = Double(frames[min(i + 1, frames.count - 1)].rms)
        return a + (b - a) * (index - Double(i))
    }

    /// A measured transient envelope with a short decay, suitable for lighting.
    func pulse(at time: Double) -> Double {
        var lo = 0, hi = onsets.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if onsets[mid] <= time { lo = mid + 1 } else { hi = mid }
        }
        guard lo > 0 else { return 0 }
        return exp(-max(0, time - onsets[lo - 1]) * 7)
    }

    static func analyze(_ url: URL) throws -> AudioAnalysis? {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        let rate = format.sampleRate
        let size = 1024
        guard rate > 0, file.length > 0, format.channelCount > 0,
              Double(file.length) / rate < 5400,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(size)),
              let plan = vDSP_create_fftsetup(10, FFTRadix(kFFTRadix2)) else { return nil }
        defer { vDSP_destroy_fftsetup(plan) }

        let count = vDSP_Length(size)
        var window = [Float](repeating: 0, count: size)
        var mono = window
        var real = [Float](repeating: 0, count: size/2)
        var imag = real
        vDSP_hann_window(&window, count, Int32(vDSP_HANN_NORM))
        let bassLimit = max(2, min(Int(180 / rate * Double(size)), size/2-2))
        let midLimit = max(bassLimit+1, min(Int(2200 / rate * Double(size)), size/2-1))
        var frames: [Frame] = []
        var onsets: [Double] = []
        var previous = Frame(rms: 0, bass: 0, mid: 0, treble: 0)
        var baseline: Float = 0
        var peak: Float = 0.0001
        let step = Double(size) / rate
        while file.framePosition < file.length {
            try Task.checkCancellation()
            try file.read(into: buffer, frameCount: AVAudioFrameCount(size))
            let n = Int(buffer.frameLength)
            guard n > 0, let channels = buffer.floatChannelData else { break }
            mono.withUnsafeMutableBufferPointer { dst in
                dst.baseAddress!.update(from: channels[0], count: n)
                if format.channelCount > 1 {
                    for channel in 1..<Int(format.channelCount) {
                        vDSP_vadd(dst.baseAddress!, 1, channels[channel], 1, dst.baseAddress!, 1, vDSP_Length(n))
                    }
                    var gain = 1 / Float(format.channelCount)
                    vDSP_vsmul(dst.baseAddress!, 1, &gain, dst.baseAddress!, 1, vDSP_Length(n))
                }
                if n < size { dst.baseAddress!.advanced(by: n).update(repeating: 0, count: size - n) }
            }
            var rms: Float = 0
            vDSP_rmsqv(mono, 1, &rms, vDSP_Length(n))
            vDSP_vmul(mono, 1, window, 1, &mono, 1, count)
            var low: Float = 0, mid: Float = 0, high: Float = 0
            real.withUnsafeMutableBufferPointer { re in
                imag.withUnsafeMutableBufferPointer { im in
                    var spectrum = DSPSplitComplex(realp: re.baseAddress!, imagp: im.baseAddress!)
                    mono.withUnsafeBytes { src in
                        vDSP_ctoz(src.bindMemory(to: DSPComplex.self).baseAddress!, 2, &spectrum, 1, count/2)
                    }
                    vDSP_fft_zrip(plan, &spectrum, 1, 10, FFTDirection(FFT_FORWARD))
                    // The DC and Nyquist components share slot zero in packed real FFT output.
                    for k in 1..<size/2 {
                        let power = re[k] * re[k] + im[k] * im[k]
                        if k <= bassLimit { low += power }
                        else if k <= midLimit { mid += power }
                        else { high += power }
                    }
                }
            }
            let frame = Frame(rms: rms, bass: sqrt(low)/Float(size),
                              mid: sqrt(mid)/Float(size), treble: sqrt(high)/Float(size))
            let flux = max(0, frame.bass - previous.bass) + 0.7 * max(0, frame.mid - previous.mid)
                       + 0.5 * max(0, frame.treble - previous.treble)
            let t = Double(frames.count) * step
            if flux > max(0.009, baseline * 2.2), t - (onsets.last ?? -1) >= 0.13 {
                onsets.append(t)
            }
            baseline += (flux - baseline) * Float(1 - exp(-step / 0.35))
            peak = max(peak, rms)
            frames.append(frame)
            previous = frame
        }
        for i in frames.indices { frames[i].rms = min(1, frames[i].rms / peak) }
        return AudioAnalysis(step: step, frames: frames, onsets: onsets, bpm: tempo(onsets))
    }

    private static func tempo(_ events: [Double]) -> Double? {
        guard events.count > 5 else { return nil }
        var votes = [Int](repeating: 0, count: 181)
        for i in 1..<events.count {
            for j in max(0, i-5)..<i {
                let interval = events[i] - events[j]
                guard interval > 0.25, interval < 2 else { continue }
                var bpm = 60 / interval
                while bpm < 70 { bpm *= 2 }
                while bpm > 175 { bpm /= 2 }
                let center = Int(bpm.rounded())
                for k in -2...2 { votes[center+k] += 3 - abs(k) }
            }
        }
        guard let index = votes.indices.max(by: { votes[$0] < votes[$1] }), votes[index] >= 8 else { return nil }
        return Double(index)
    }
}
