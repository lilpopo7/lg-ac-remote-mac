import AppKit
import AVFoundation

/// Detent clicks and trackpad taps for the temperature dial and buttons.
/// The sounds are synthesized (a few milliseconds of a decaying tone), so there are no audio files.
@MainActor
final class TickFeedback {
    static let shared = TickFeedback()

    private static let soundKey = "soundFeedback"

    var soundEnabled: Bool {
        didSet { UserDefaults.standard.set(soundEnabled, forKey: Self.soundKey) }
    }

    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private var major: AVAudioPCMBuffer?
    private var minor: AVAudioPCMBuffer?
    private var soft: AVAudioPCMBuffer?
    private var bump: AVAudioPCMBuffer?
    private var lastTick: CFTimeInterval = 0
    private var idleStop: Task<Void, Never>?

    private init() {
        soundEnabled = UserDefaults.standard.object(forKey: Self.soundKey) as? Bool ?? true
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1) else { return }
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        major = Self.click(format, frequency: 2_350, length: 0.030, gain: 0.42)
        minor = Self.click(format, frequency: 1_650, length: 0.020, gain: 0.26)
        soft = Self.click(format, frequency: 1_250, length: 0.024, gain: 0.30)
        bump = Self.click(format, frequency: 420, length: 0.070, gain: 0.55)
        engine.prepare()
    }

    /// Starts the audio engine ahead of time so the first click isn't late.
    func warmUp() {
        guard soundEnabled else { return }
        startEngine()
        scheduleIdleStop()
    }

    /// One detent of the dial. `major` = a whole degree.
    func tick(major isMajor: Bool) {
        let now = CACurrentMediaTime()
        defer { lastTick = now }
        guard now - lastTick > 0.014 else { return }   // very fast flicks: don't machine-gun
        haptic(isMajor ? .alignment : .generic)
        play(isMajor ? major : minor)
    }

    /// A button press (mode, fan, presets).
    func tap() {
        haptic(.generic)
        play(soft)
    }

    /// Hit the end of the range.
    func edge() {
        haptic(.levelChange)
        play(bump)
    }

    private func haptic(_ pattern: NSHapticFeedbackManager.FeedbackPattern) {
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
    }

    private func play(_ buffer: AVAudioPCMBuffer?) {
        guard soundEnabled, let buffer else { return }
        startEngine()
        guard engine.isRunning else { return }
        player.scheduleBuffer(buffer, at: nil, options: .interrupts)
        if !player.isPlaying { player.play() }
        scheduleIdleStop()
    }

    private func startEngine() {
        if !engine.isRunning { try? engine.start() }
    }

    /// Release the audio device when the dial has been still for a while.
    private func scheduleIdleStop() {
        idleStop?.cancel()
        idleStop = Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled, let self else { return }
            self.player.stop()
            self.engine.pause()
        }
    }

    private static func click(_ format: AVAudioFormat, frequency: Double, length: Double, gain: Float) -> AVAudioPCMBuffer? {
        let rate = format.sampleRate
        let frames = AVAudioFrameCount(rate * length)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames),
              let samples = buffer.floatChannelData?[0] else { return nil }
        buffer.frameLength = frames
        let decay = length / 5
        for i in 0..<Int(frames) {
            let t = Double(i) / rate
            let attack = min(1, t / 0.0006)
            let envelope = attack * exp(-t / decay)
            // A main tone plus an inharmonic overtone reads as a small mechanical detent rather than a beep.
            let tone = sin(2 * .pi * frequency * t) + 0.35 * sin(2 * .pi * frequency * 2.76 * t)
            samples[i] = Float(tone * envelope) * gain * 0.7
        }
        return buffer
    }
}
