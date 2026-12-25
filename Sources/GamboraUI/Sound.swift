import AVFoundation
import Foundation

/// Short synthesised sounds: a wooden clack for moves and a soft two-note chime for checks and results.
@MainActor
final class SoundPlayer {
    enum Effect { case move, capture, chime }

    private var engine: AVAudioEngine?
    private var node: AVAudioPlayerNode?
    private var buffers: [Effect: AVAudioPCMBuffer] = [:]
    private let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!

    func play(_ effect: Effect, volume: Double) {
        guard volume > 0.01, prepare(), let node, let buffer = buffers[effect] else { return }
        node.volume = Float(volume)
        node.scheduleBuffer(buffer, at: nil)
        if !node.isPlaying { node.play() }
    }

    private func prepare() -> Bool {
        if let engine { return engine.isRunning || (try? engine.start()) != nil }
        let engine = AVAudioEngine(), node = AVAudioPlayerNode()
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        guard (try? engine.start()) != nil else { return false }
        self.engine = engine
        self.node = node
        buffers = [.move: SoundPlayer.clack(format, pitch: 1, strength: 0.55), .capture: SoundPlayer.clack(format, pitch: 0.78, strength: 0.9),
                   .chime: SoundPlayer.chime(format)]
        return true
    }

    private static func buffer(_ format: AVAudioFormat, seconds: Double, _ sample: (Double) -> Double) -> AVAudioPCMBuffer {
        let count = Int(seconds * format.sampleRate)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))!
        buffer.frameLength = AVAudioFrameCount(count)
        let out = buffer.floatChannelData![0]
        for i in 0..<count { out[i] = Float(max(-1, min(1, sample(Double(i) / format.sampleRate)))) }
        return buffer
    }

    /// Wood on wood: a click of noise over three quickly fading resonances.
    static func clack(_ format: AVAudioFormat, pitch: Double, strength: Double) -> AVAudioPCMBuffer {
        var state: UInt32 = 0x1234_5678
        return buffer(format, seconds: 0.16) { t in
            state = state &* 1_664_525 &+ 1_013_904_223
            let noise = Double(state >> 16) / 32_768 - 1
            let body = sin(2 * .pi * 420 * pitch * t) * exp(-t * 52) + 0.6 * sin(2 * .pi * 1_130 * pitch * t) * exp(-t * 85)
                + 0.3 * sin(2 * .pi * 2_350 * pitch * t) * exp(-t * 130)
            return (body * 0.6 + noise * exp(-t * 420) * 0.5) * strength * min(1, t * 4_000)
        }
    }

    static func chime(_ format: AVAudioFormat) -> AVAudioPCMBuffer {
        buffer(format, seconds: 0.9) { t in
            func bell(_ f: Double, _ start: Double) -> Double {
                let u = t - start
                return u < 0 ? 0 : (sin(2 * .pi * f * u) + 0.25 * sin(2 * .pi * f * 2.01 * u)) * exp(-u * 6) * min(1, u * 400)
            }
            return (bell(659.3, 0) + bell(987.8, 0.11)) * 0.20
        }
    }
}
