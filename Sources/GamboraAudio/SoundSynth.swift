import Foundation

/// Builds every sound from sine waves and filtered noise. There are no recordings in the app.
public enum SoundSynth {
    public static let sampleRate = 44_100.0

    /// Mono samples between -1 and 1. The same event and profile always give the same samples.
    public static func samples(_ event: SoundEvent, _ profile: SoundProfile) -> [Float] {
        var patch = Patch(seconds: length(event, profile))
        let body = Body.of(profile)
        switch event {
        case .move:
            patch.knock(body)
            // The base of the piece settles just after the first contact.
            patch.knock(body, at: 0.019, level: 0.20, pitch: 1.34)
        case .capture:
            patch.knock(body, level: 0.72, pitch: 1.24)
            patch.knock(body, at: 0.064, level: 1, pitch: 0.92)
            patch.knock(body, at: 0.086, level: 0.18, pitch: 1.4)
        case .castle:
            patch.knock(body, level: 0.72, pitch: 1.06)
            patch.knock(body, at: 0.155, level: 1, pitch: 0.88)
        case .promotion: promotion(&patch, profile)
        case .check: check(&patch, profile)
        case .checkmate: checkmate(&patch, profile)
        case .draw: draw(&patch, profile)
        case .gameStart:
            patch.knock(body, level: 0.55, pitch: 1.12)
            patch.knock(body, at: 0.14, level: 0.75, pitch: 0.96)
            patch.note(profile == .slate ? 329.63 : 392, 0.30, at: 0.15, Bell.of(profile), length: 0.7)
        case .illegal:
            patch.knock(body, level: 0.8, pitch: 0.52)
            patch.knock(body, at: 0.095, level: 0.55, pitch: 0.47)
            patch.soften(above: 620)
        case .select:
            patch.knock(body, level: 1, pitch: 1.55)
            patch.soften(above: 2_400)
        case .tick:
            patch.tone(body.base * 3.2, 1, decay: 0.006, attack: 0.0004)
            patch.tone(body.base * 5.1, 0.35, decay: 0.003, attack: 0.0004)
        }
        if event != .tick, event != .select { patch.addRoom(profile == .minimal ? 0.05 : 0.11) }
        return patch.finished(peak: peak(event) * (profile == .minimal ? 0.46 : profile == .slate ? 0.95 : 1))
    }

    /// Samples as they leave the app at the chosen volume.
    public static func samples(_ event: SoundEvent, _ settings: SoundSettings) -> [Float] {
        let gain = settings.gain(event.category)
        return samples(event, settings.profile).map { $0 * gain }
    }

    private static func length(_ event: SoundEvent, _ profile: SoundProfile) -> Double {
        let shorter = profile == .minimal ? 0.6 : 1.0
        switch event {
        case .move: return 0.26
        case .capture: return 0.34
        case .castle: return 0.42
        case .promotion: return 1.5 * shorter
        case .check: return 1.4 * shorter
        case .checkmate: return 2.8 * shorter
        case .draw: return 1.5 * shorter
        case .gameStart: return 0.9
        case .select: return 0.12
        case .illegal: return 0.32
        case .tick: return 0.05
        }
    }

    private static func peak(_ event: SoundEvent) -> Double {
        switch event {
        case .move: return 0.62
        case .capture: return 0.78
        case .castle: return 0.66
        case .promotion: return 0.50
        case .check: return 0.46
        case .checkmate: return 0.60
        case .draw: return 0.40
        case .gameStart: return 0.38
        case .select: return 0.20
        case .illegal: return 0.34
        case .tick: return 0.18
        }
    }

    // MARK: Tones

    private static func promotion(_ patch: inout Patch, _ profile: SoundProfile) {
        let notes: [Double]
        switch profile {
        case .wood: notes = [523.25, 659.26, 783.99, 1_046.50]
        case .slate: notes = [440, 554.37, 659.26, 880]
        case .minimal: notes = [659.26, 987.77]
        }
        for (index, frequency) in notes.enumerated() { patch.note(frequency, 0.7 + 0.1 * Double(index), at: 0.078 * Double(index), Bell.of(profile)) }
    }

    private static func check(_ patch: inout Patch, _ profile: SoundProfile) {
        switch profile {
        case .wood:
            // A bell with a low hum under it, and a soft horn that swells behind the strike.
            for (ratio, level, decay) in [(0.5, 0.45, 0.80), (1, 1, 0.62), (1.19, 0.30, 0.44), (1.5, 0.24, 0.36), (2, 0.38, 0.30), (2.74, 0.16, 0.16)] {
                patch.tone(392 * ratio, level, decay: decay, attack: 0.003)
            }
            patch.horn(196, 0.55, at: 0.01, length: 0.34)
        case .slate:
            patch.note(311.13, 1, Bell.of(.slate), length: 1.3)
            patch.note(466.16, 0.5, at: 0.05, Bell.of(.slate))
            patch.horn(155.56, 0.30, at: 0.02, length: 0.40)
        case .minimal:
            patch.note(587.33, 1, Bell.of(.minimal))
            patch.note(440, 0.8, at: 0.12, Bell.of(.minimal))
        }
    }

    /// A short leading chord that resolves into a full one.
    private static func checkmate(_ patch: inout Patch, _ profile: SoundProfile) {
        let bell = Bell.of(profile)
        let first: [Double], last: [Double]
        switch profile {
        case .wood:
            first = [196, 246.94, 293.66, 349.23]
            last = [130.81, 196, 261.63, 329.63, 392, 523.25]
        case .slate:
            first = [164.81, 207.65, 246.94, 293.66]
            last = [110, 164.81, 220, 277.18, 329.63, 440]
        case .minimal:
            first = [392]
            last = [261.63, 392, 523.25]
        }
        for (index, frequency) in first.enumerated() { patch.note(frequency, 0.55, at: 0.008 * Double(index), bell, length: 0.42) }
        for (index, frequency) in last.enumerated() { patch.note(frequency, index == 0 ? 0.9 : 0.72, at: 0.34 + 0.016 * Double(index), bell, length: 1.9) }
        if profile != .minimal { patch.horn(last[0], 0.6, at: 0.34, length: 0.75) }
    }

    /// An open chord that neither rises nor falls.
    private static func draw(_ patch: inout Patch, _ profile: SoundProfile) {
        let chord: [Double]
        switch profile {
        case .wood: chord = [174.61, 261.63, 349.23, 392]
        case .slate: chord = [146.83, 220, 293.66, 329.63]
        case .minimal: chord = [349.23, 392]
        }
        for (index, frequency) in chord.enumerated() { patch.note(frequency, 0.7, at: 0.02 * Double(index), Bell.of(profile), length: 1.1) }
        patch.soften(above: 850)
    }
}

/// How a piece sounds when it lands: a few fading resonances, a low thump and a grain of contact noise.
private struct Body {
    let base: Double
    /// Frequency as a multiple of the base, level, and decay in seconds.
    let modes: [(ratio: Double, level: Double, decay: Double)]
    let thump: (frequency: Double, level: Double, decay: Double)
    let contact: (level: Double, decay: Double, low: Double, high: Double)

    static func of(_ profile: SoundProfile) -> Body {
        switch profile {
        case .wood:
            return Body(base: 392, modes: [(1, 1, 0.030), (1.86, 0.62, 0.020), (2.91, 0.38, 0.013), (4.73, 0.20, 0.008), (7.1, 0.10, 0.005)],
                        thump: (148, 0.55, 0.045), contact: (0.55, 0.0024, 900, 5_200))
        case .slate:
            return Body(base: 226, modes: [(1, 1, 0.044), (1.52, 0.46, 0.030), (2.76, 0.24, 0.014), (5.4, 0.16, 0.006), (8.9, 0.08, 0.004)],
                        thump: (84, 0.90, 0.062), contact: (0.26, 0.0040, 250, 2_400))
        case .minimal:
            return Body(base: 300, modes: [(1, 1, 0.018), (2, 0.14, 0.010)], thump: (172, 0.40, 0.022), contact: (0.05, 0.0020, 500, 2_500))
        }
    }
}

/// How a held note sounds.
private struct Bell {
    let partials: [(ratio: Double, level: Double, decay: Double)]
    let attack: Double

    static func of(_ profile: SoundProfile) -> Bell {
        switch profile {
        case .wood: return Bell(partials: [(1, 1, 0.55), (2, 0.42, 0.38), (3, 0.20, 0.24), (4.02, 0.10, 0.15)], attack: 0.004)
        case .slate: return Bell(partials: [(1, 1, 0.52), (2.32, 0.28, 0.30), (4.25, 0.14, 0.16), (6.63, 0.06, 0.09)], attack: 0.003)
        case .minimal: return Bell(partials: [(1, 1, 0.30), (2, 0.08, 0.16)], attack: 0.012)
        }
    }
}

/// A stretch of sound under construction.
private struct Patch {
    private var out: [Double]
    private var noise: UInt32 = 0x2F6E_2B1

    init(seconds: Double) { out = [Double](repeating: 0, count: Int(seconds * SoundSynth.sampleRate)) }

    /// A sine wave with a short attack that then fades. With bend it starts higher and falls to its pitch.
    mutating func tone(_ frequency: Double, _ level: Double, at start: Double = 0, decay: Double, attack: Double = 0.0006, bend: Double = 0) {
        let rate = SoundSynth.sampleRate
        var phase = 0.0
        for index in Int(start * rate)..<out.count {
            let t = Double(index) / rate - start, fade = exp(-t / decay)
            if t > attack, fade < 0.0002 { break }
            phase += 2 * .pi * frequency * (1 + bend * exp(-t / 0.010)) / rate
            out[index] += sin(phase) * level * fade * min(1, max(0, t) / attack)
        }
    }

    mutating func knock(_ body: Body, at start: Double = 0, level: Double = 1, pitch: Double = 1) {
        for mode in body.modes { tone(body.base * pitch * mode.ratio, level * mode.level, at: start, decay: mode.decay) }
        tone(body.thump.frequency * pitch.squareRoot(), level * body.thump.level, at: start, decay: body.thump.decay, attack: 0.0015, bend: 0.35)
        grain(level * body.contact.level, at: start, decay: body.contact.decay, low: body.contact.low * pitch, high: body.contact.high * pitch)
    }

    /// Noise between two frequencies that is over almost at once.
    private mutating func grain(_ level: Double, at start: Double, decay: Double, low: Double, high: Double) {
        let rate = SoundSynth.sampleRate, first = Int(start * rate)
        let up = 1 - exp(-2 * .pi * high / rate), down = 1 - exp(-2 * .pi * low / rate)
        var smooth = 0.0, slow = 0.0
        for index in first..<min(out.count, first + Int(decay * 9 * rate)) {
            noise ^= noise << 13
            noise ^= noise >> 17
            noise ^= noise << 5
            smooth += up * (Double(noise) / Double(UInt32.max) * 2 - 1 - smooth)
            slow += down * (smooth - slow)
            let t = Double(index - first) / rate
            out[index] += (smooth - slow) * level * 2.2 * exp(-t / decay) * min(1, t * 6_000)
        }
    }

    mutating func note(_ frequency: Double, _ level: Double, at start: Double = 0, _ bell: Bell, length: Double = 1) {
        for partial in bell.partials { tone(frequency * partial.ratio, level * partial.level, at: start, decay: partial.decay * length, attack: bell.attack) }
    }

    /// A soft brass tone: harmonics that open up slowly and close again.
    mutating func horn(_ frequency: Double, _ level: Double, at start: Double, length: Double) {
        for harmonic in 1...6 {
            let n = Double(harmonic)
            tone(frequency * n, level / pow(n, 1.35), at: start, decay: length / (0.7 + 0.3 * n), attack: 0.035 + 0.012 * n)
        }
    }

    /// Two passes of a gentle low-pass filter.
    mutating func soften(above frequency: Double) {
        let share = 1 - exp(-2 * .pi * frequency / SoundSynth.sampleRate)
        for _ in 0..<2 {
            var value = 0.0
            for index in out.indices {
                value += share * (out[index] - value)
                out[index] = value
            }
        }
    }

    /// A few quiet early reflections, so the sound sits in a room.
    mutating func addRoom(_ level: Double) {
        let dry = out
        for (delay, share) in [(0.0113, 1.0), (0.0191, 0.72), (0.0297, 0.5), (0.0419, 0.32)] {
            let offset = Int(delay * SoundSynth.sampleRate)
            var value = 0.0
            for index in offset..<max(offset, out.count) {
                value += 0.32 * (dry[index - offset] - value)
                out[index] += value * share * level * 2
            }
        }
    }

    /// Scales to the wanted peak and fades the end to silence, so nothing clicks.
    func finished(peak: Double) -> [Float] {
        let tail = min(out.count / 4, Int(0.012 * SoundSynth.sampleRate))
        var result = out
        for index in 0..<tail { result[result.count - 1 - index] *= Double(index) / Double(tail) }
        let highest = result.reduce(0) { max($0, abs($1)) }
        guard highest > 0 else { return result.map { _ in 0 } }
        return result.map { Float($0 / highest * peak) }
    }
}
