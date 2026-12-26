import Foundation

/// Every effect is synthesised in code, so there are no audio assets to ship.
enum SFXSynth {
    static let rate = 44100.0

    static func render(_ pad: SFXPad) -> [Float] {
        var out: [Float]
        switch pad {
        case .airhorn: out = airhorn()
        case .scratch: out = scratch()
        case .siren: out = siren()
        case .laser: out = laser()
        case .brake: out = brake()
        case .boom: out = boom()
        case .clap: out = clap()
        case .riser: out = riser()
        }
        let peak = out.reduce(0) { max($0, abs($1)) }
        if peak > 0 { let g = 0.9 / peak; out = out.map { $0 * g } }
        return out
    }

    private static func tau(_ x: Double) -> Double { 2 * .pi * x }

    /// Three stacked, slightly dissonant horns with a pitch sag at the end.
    private static func airhorn() -> [Float] {
        let n = Int(1.5 * rate)
        let freqs = [415.3, 523.3, 622.3]
        var phases = [Double](repeating: 0, count: freqs.count)
        var rng = SplitMix64(seed: 1)
        var lp = 0.0
        var out = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let t = Double(i) / rate
            let fall = t > 1.0 ? 1 - 0.07 * min((t - 1.0) / 0.5, 1) : 1
            let vib = 1 + 0.006 * sin(tau(5.5 * t))
            var s = 0.0
            for v in 0..<freqs.count {
                phases[v] += freqs[v] * fall * vib / rate
                for k in 1...8 { s += sin(tau(Double(k) * phases[v])) / Double(k) }
            }
            s += 0.05 * (rng.unit() * 2 - 1)
            s *= min(t / 0.012, 1) * (t > 1.1 ? exp(-(t - 1.1) * 9) : 1) * (1 + 0.05 * sin(tau(7 * t)))
            lp += (s - lp) * 0.45
            out[i] = Float(tanh(lp * 0.55))
        }
        return out
    }

    /// A buzzy loop dragged back and forth at varying speed; louder and higher the faster it moves.
    private static func scratch() -> [Float] {
        let len = Int(0.25 * rate)
        var rng = SplitMix64(seed: 2)
        var src = [Float](repeating: 0, count: len)
        var ph = 0.0
        for i in 0..<len {
            ph += 120 / rate
            var x = 0.0
            for k in 1...14 { x += sin(tau(Double(k) * ph)) * ((3...9).contains(k) ? 2.0 : 1.0) / Double(k) }
            src[i] = Float(x + 0.5 * (rng.unit() * 2 - 1))
        }
        let dur = 0.65
        let n = Int(dur * rate)
        var out = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let t = Double(i) / rate
            let phi = tau(2.6 * t + 3.5 * t * t)
            let pos = Double(len) * (0.5 + 0.45 * sin(phi))
            let speed = abs(0.45 * Double(len) * cos(phi) * tau(2.6 + 7 * t)) / rate
            let i0 = min(max(Int(pos), 0), len - 2)
            let frac = Float(pos - Double(i0))
            let sample = src[i0] * (1 - frac) + src[i0 + 1] * frac
            let amp = pow(min(speed * 0.9, 1), 0.7)
            let env = min(t / 0.01, 1) * min((dur - t) / 0.04, 1)
            out[i] = sample * Float(amp * env)
        }
        return out
    }

    /// Dub siren: triangle-swept tone with an echo tail.
    private static func siren() -> [Float] {
        let body = Int(1.6 * rate), tail = Int(0.6 * rate)
        var out = [Float](repeating: 0, count: body + tail)
        var phase = 0.0
        for i in 0..<body {
            let t = Double(i) / rate
            let tri = abs((t * 1.25).truncatingRemainder(dividingBy: 1) * 2 - 1)
            phase += (700 + 450 * tri) / rate
            let s = sin(tau(phase)) + 0.3 * sin(tau(2 * phase))
            out[i] = Float(s * min(t / 0.02, 1) * min((1.6 - t) / 0.25, 1))
        }
        let delay = Int(0.22 * rate)
        for i in delay..<out.count { out[i] += out[i - delay] * 0.38 }
        return out
    }

    private static func laser() -> [Float] {
        let n = Int(0.4 * rate)
        var phase = 0.0
        var out = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let t = Double(i) / rate
            phase += (2400 * exp(-9 * t) + 180) / rate
            let saw = 2 * (phase - floor(phase + 0.5))
            out[i] = Float((sin(tau(phase)) * 0.7 + saw * 0.3) * exp(-4 * t) * min(t / 0.004, 1))
        }
        return out
    }

    /// Turntable power-off: a chord whose pitch and level slide to a stop.
    private static func brake() -> [Float] {
        let dur = 1.0
        let n = Int(dur * rate)
        let freqs = [220.0, 277.2, 329.6]
        var phases = [Double](repeating: 0, count: 3)
        var rng = SplitMix64(seed: 3)
        var out = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let t = Double(i) / rate
            let speed = pow(max(1 - t / dur, 0), 1.6)
            var s = 0.0
            for v in 0..<3 {
                phases[v] += freqs[v] * speed / rate
                for k in 1...6 { s += sin(tau(Double(k) * phases[v])) / Double(k) }
            }
            s += 0.15 * (rng.unit() * 2 - 1) * speed
            out[i] = Float(tanh(s * 0.4) * sqrt(speed) * min(t / 0.005, 1))
        }
        return out
    }

    /// Sub drop: pitch-falling sine plus a noise thump.
    private static func boom() -> [Float] {
        let n = Int(1.3 * rate)
        var rng = SplitMix64(seed: 4)
        var phase = 0.0, lp = 0.0
        var out = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let t = Double(i) / rate
            phase += (38 + 140 * exp(-14 * t)) / rate
            lp += ((rng.unit() * 2 - 1) - lp) * 0.08
            let s = sin(tau(phase)) * exp(-2.8 * t) + lp * 0.9 * exp(-30 * t)
            out[i] = Float(tanh(s * 1.6) * min(t / 0.002, 1))
        }
        return out
    }

    /// Three quick noise bursts plus a short room tail.
    private static func clap() -> [Float] {
        let n = Int(0.45 * rate)
        var rng = SplitMix64(seed: 5)
        var lo = 0.0, prev = 0.0, hp = 0.0
        var out = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let t = Double(i) / rate
            let raw = rng.unit() * 2 - 1
            lo += (raw - lo) * 0.45
            hp = 0.9 * (hp + lo - prev); prev = lo      // band-pass ≈ 700 Hz … 6 kHz
            var env = 0.0
            for burst in 0..<3 where t >= Double(burst) * 0.012 { env = exp(-(t - Double(burst) * 0.012) * 110) }
            if t >= 0.036 { env = max(env, 0.8 * exp(-(t - 0.036) * 22)) }
            out[i] = Float(hp * env)
        }
        return out
    }

    private static func riser() -> [Float] {
        let dur = 2.0
        let n = Int(dur * rate)
        var rng = SplitMix64(seed: 6)
        var phase = 0.0, lp = 0.0
        var out = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let t = Double(i) / rate, u = t / dur
            phase += 150 * pow(16, u) / rate
            var s = 0.0
            for k in 1...6 { s += sin(tau(Double(k) * phase)) / Double(k) }
            lp += ((rng.unit() * 2 - 1) - lp) * (0.05 + 0.6 * u)
            out[i] = Float((s * 0.5 + lp * u) * pow(u, 1.6) * min((dur - t) / 0.05, 1))
        }
        return out
    }
}

