import AVFoundation
import Foundation
import TankBattleCore

/// Real-time lock-free audio host wrapping `SynthEngine`.
/// Follows `Game_Building_Guide.md`: acquires `lock` **once** at the top of the render callback
/// to drain pending events and parameters — never inside the per-sample loop.
final class AudioOutput {
    private let engine = AVAudioEngine()
    private let synth: SynthEngine
    private var sourceNode: AVAudioSourceNode?
    private let lock = NSLock()

    private var pendingEvents: [SoundEvent] = []
    private var desiredHiRes = false
    private var desiredSoundOn = true
    private var desiredMusicOn = true
    private var desiredThrottle: Float = 0
    private var desiredTurn: Float = 0
    private var desiredPlaying = false
    private var desiredEmitters = AudioEmitterState()
    private var running = false

    init() {
        let rate: Float = 48_000
        self.synth = SynthEngine(sampleRate: rate)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: 2) else { return }

        let node = AVAudioSourceNode(format: format) { [weak self] _, _, frameCount, audioBufferList -> OSStatus in
            guard let self else { return noErr }
            let abl = UnsafeMutableAudioBufferListPointer(audioBufferList)
            guard abl.count >= 2,
                  let left = abl[0].mData?.assumingMemoryBound(to: Float.self),
                  let right = abl[1].mData?.assumingMemoryBound(to: Float.self) else {
                return noErr
            }

            // Single lock acquisition at top of buffer callback.
            self.lock.lock()
            let events = self.pendingEvents
            self.pendingEvents.removeAll(keepingCapacity: true)
            let hiRes = self.desiredHiRes
            let snd = self.desiredSoundOn
            let mus = self.desiredMusicOn
            let thr = self.desiredThrottle
            let trn = self.desiredTurn
            let playing = self.desiredPlaying
            let em = self.desiredEmitters
            self.lock.unlock()

            self.synth.isHiRes = hiRes
            self.synth.soundEnabled = snd
            self.synth.musicEnabled = mus
            self.synth.engineThrottle = thr
            self.synth.engineTurn = trn
            self.synth.isPlaying = playing
            self.synth.emitters = em
            for ev in events {
                self.synth.trigger(ev)
            }

            self.synth.renderStereo(left: left, right: right, frames: Int(frameCount))
            return noErr
        }

        self.sourceNode = node
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
    }

    func start() {
        guard !running else { return }
        do {
            try engine.start()
            running = true
        } catch {
            // Audio may be unavailable in headless snapshot environments.
            running = false
        }
    }

    func stop() {
        guard running else { return }
        engine.stop()
        running = false
    }

    func sync(
        events: [SoundEvent],
        isHiRes: Bool,
        soundEnabled: Bool,
        musicEnabled: Bool,
        throttle: Float,
        turn: Float,
        isPlaying: Bool,
        emitters: AudioEmitterState
    ) {
        lock.lock()
        if !events.isEmpty { pendingEvents.append(contentsOf: events) }
        desiredHiRes = isHiRes
        desiredSoundOn = soundEnabled
        desiredMusicOn = musicEnabled
        desiredThrottle = throttle
        desiredTurn = turn
        desiredPlaying = isPlaying
        desiredEmitters = emitters
        lock.unlock()
    }
}
