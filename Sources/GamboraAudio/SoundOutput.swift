import AVFoundation
import CoreAudio
import Foundation

/// The sound hardware. All of it runs on one background queue, so a slow or missing device never holds up the app.
final class SoundOutput: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.gambora.sound", qos: .userInteractive)
    private let format = AVAudioFormat(standardFormatWithSampleRate: SoundSynth.sampleRate, channels: 1)!
    private var engine: AVAudioEngine?
    /// A few voices take turns. A new sound replaces the oldest one, so sounds never pile up.
    private var voices: [AVAudioPlayerNode] = []
    private var next = 0
    private var buffers: [String: AVAudioPCMBuffer] = [:]
    private var observer: NSObjectProtocol?
    private var retryAfter = -Double.infinity
    private var useCount = 0

    private static let voiceCount = 4
    /// The engine rests after this many seconds without a sound.
    private static let idleSeconds = 20.0
    /// After a failure the hardware is left alone for this long.
    private static let retrySeconds = 30.0

    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }

    func silence() {
        queue.async { self.voices.forEach { $0.stop() } }
    }

    func play(_ cue: SoundCue, _ profile: SoundProfile) {
        queue.async {
            guard self.start(), let buffer = self.buffer(cue.event, profile) else { return }
            let voice = self.voices[self.next]
            self.next = (self.next + 1) % self.voices.count
            voice.volume = cue.gain
            voice.pan = Float(cue.pan)
            voice.scheduleBuffer(buffer, at: nil, options: .interrupts)
            // The device can disappear at any moment, and a voice must not start without a running engine.
            guard self.engine?.isRunning == true else { return }
            voice.play()
            self.restLater()
        }
    }

    private func buffer(_ event: SoundEvent, _ profile: SoundProfile) -> AVAudioPCMBuffer? {
        let key = profile.rawValue + "." + event.rawValue
        if let ready = buffers[key] { return ready }
        let samples = SoundSynth.samples(event, profile)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)), let channel = buffer.floatChannelData?[0] else { return nil }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        for (index, sample) in samples.enumerated() { channel[index] = sample }
        buffers[key] = buffer
        return buffer
    }

    /// Gets the engine running. Returns false, and stays quiet for a while, when there is nothing to play on.
    private func start() -> Bool {
        if let engine, engine.isRunning { return true }
        let now = ProcessInfo.processInfo.systemUptime
        guard now >= retryAfter else { return false }
        if engine == nil { build() }
        if let engine, (try? engine.start()) != nil { return true }
        drop()
        retryAfter = now + SoundOutput.retrySeconds
        return false
    }

    private func build() {
        // Without an output device the engine must not be asked for one.
        guard SoundOutput.hasDevice else { return }
        let engine = AVAudioEngine()
        let hardware = engine.outputNode.outputFormat(forBus: 0)
        guard hardware.sampleRate > 0, hardware.channelCount > 0,
              let stereo = AVAudioFormat(standardFormatWithSampleRate: SoundSynth.sampleRate, channels: 2) else { return }
        let mixer = AVAudioMixerNode()
        // The limiter catches the rare moment when several sounds peak together.
        let limiter = AVAudioUnitEffect(audioComponentDescription: AudioComponentDescription(
            componentType: kAudioUnitType_Effect, componentSubType: kAudioUnitSubType_PeakLimiter,
            componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0))
        engine.attach(mixer)
        engine.attach(limiter)
        engine.connect(mixer, to: limiter, format: stereo)
        engine.connect(limiter, to: engine.mainMixerNode, format: stereo)
        voices = (0..<SoundOutput.voiceCount).map { _ in
            let voice = AVAudioPlayerNode()
            engine.attach(voice)
            engine.connect(voice, to: mixer, format: format)
            return voice
        }
        engine.prepare()
        self.engine = engine
        // Headphones were plugged in, or the device is gone: start afresh with the next sound.
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in
            self?.queue.async { self?.drop() }
        }
    }

    private func drop() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        engine?.stop()
        engine = nil
        voices = []
        next = 0
    }

    private func restLater() {
        useCount += 1
        let count = useCount
        queue.asyncAfter(deadline: .now() + SoundOutput.idleSeconds) { [weak self] in
            guard let self, self.useCount == count else { return }
            self.voices.forEach { $0.stop() }
            self.engine?.pause()
        }
    }

    static var hasDevice: Bool {
        var device = AudioObjectID(kAudioObjectUnknown), size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        return AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr && device != kAudioObjectUnknown
    }
}
