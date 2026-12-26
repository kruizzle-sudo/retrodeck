import Foundation
import Accelerate
import os

/// Turns raw mono PCM into log-spaced, 0...1 band levels. Platform independent so it can be tested on macOS.
final class BandAnalyzer: @unchecked Sendable {
    static let fftSize = 2048

    let bandCount: Int
    private let log2n = vDSP_Length(log2(Double(BandAnalyzer.fftSize)))
    private let setup: FFTSetup
    private var window = [Float](repeating: 0, count: BandAnalyzer.fftSize)
    private var ring = [Float](repeating: 0, count: BandAnalyzer.fftSize)
    private var windowed = [Float](repeating: 0, count: BandAnalyzer.fftSize)
    private var real = [Float](repeating: 0, count: BandAnalyzer.fftSize / 2)
    private var imag = [Float](repeating: 0, count: BandAnalyzer.fftSize / 2)
    private var mags = [Float](repeating: 0, count: BandAnalyzer.fftSize / 2)
    private var edges: [Int] = []
    private var edgesRate: Double = 0
    private let output: OSAllocatedUnfairLock<[Float]>

    init(bandCount: Int) {
        self.bandCount = bandCount
        setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))!
        vDSP_hann_window(&window, vDSP_Length(Self.fftSize), Int32(vDSP_HANN_NORM))
        output = OSAllocatedUnfairLock(initialState: Array(repeating: 0, count: bandCount))
    }

    deinit { vDSP_destroy_fftsetup(setup) }

    var latest: [Float] { output.withLock { $0 } }

    func reset() {
        output.withLock { $0 = Array(repeating: 0, count: bandCount) }
        ring = Array(repeating: 0, count: Self.fftSize)
    }

    /// Feed samples from the audio thread; analyses the most recent `fftSize` samples.
    func feed(_ samples: UnsafePointer<Float>, count: Int, sampleRate: Double) {
        let n = Self.fftSize
        if count >= n {
            ring.withUnsafeMutableBufferPointer { $0.baseAddress!.update(from: samples + (count - n), count: n) }
        } else {
            ring.withUnsafeMutableBufferPointer { r in
                r.baseAddress!.update(from: r.baseAddress! + count, count: n - count)
                (r.baseAddress! + (n - count)).update(from: samples, count: count)
            }
        }
        if edgesRate != sampleRate { buildEdges(sampleRate: sampleRate) }

        vDSP_vmul(ring, 1, window, 1, &windowed, 1, vDSP_Length(n))
        windowed.withUnsafeBufferPointer { wp in
            wp.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: n / 2) { cp in
                real.withUnsafeMutableBufferPointer { rp in
                    imag.withUnsafeMutableBufferPointer { ip in
                        var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                        vDSP_ctoz(cp, 2, &split, 1, vDSP_Length(n / 2))
                        vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                        vDSP_zvmags(&split, 1, &mags, 1, vDSP_Length(n / 2))
                    }
                }
            }
        }

        var bands = [Float](repeating: 0, count: bandCount)
        for k in 0..<bandCount {
            let lo = edges[k], hi = min(max(edges[k + 1], lo + 1), mags.count)
            var power: Float = 0
            mags.withUnsafeBufferPointer { vDSP_sve($0.baseAddress! + lo, 1, &power, vDSP_Length(hi - lo)) }
            power /= Float(hi - lo)
            // zrip output is scaled by 2; normalise so a full-scale sine ≈ 1.0 (Hann-normalised window).
            let amplitude = sqrt(power) / Float(n)
            var db = 20 * log10(amplitude + 1e-9)
            db += 14 * Float(k) / Float(bandCount)       // music rolls off ~3 dB/oct; tilt so treble is visible
            bands[k] = min(max((db + 78) / 58, 0), 1)    // -78 dB…-20 dB → 0…1
        }
        let result = bands
        output.withLock { $0 = result }
    }

    private func buildEdges(sampleRate: Double) {
        let n = Double(Self.fftSize)
        let fMin = 40.0
        let fMax = min(16_000.0, sampleRate / 2 * 0.95)
        edges = (0...bandCount).map { i in
            let f = fMin * pow(fMax / fMin, Double(i) / Double(bandCount))
            return min(max(Int((f * n / sampleRate).rounded()), 1), Self.fftSize / 2 - 1)
        }
        edgesRate = sampleRate
    }
}
