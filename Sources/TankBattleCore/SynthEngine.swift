import Foundation

/// Snapshot of nearby continuous spatialized emitters passed once per audio buffer.
public struct AudioEmitterState: Equatable, Sendable {
    public var missileActive: Bool = false
    public var missilePan: Float = 0
    public var missileDistance: Float = 100
    public var missileApproach: Float = 0   // +1 approaching fast, 0 stationary, -1 receding

    public var saucerActive: Bool = false
    public var saucerPan: Float = 0
    public var saucerDistance: Float = 100

    public var supertankActive: Bool = false
    public var supertankPan: Float = 0
    public var supertankDistance: Float = 100

    public init() {}
}

/// 100% scratch-synthesized dual-mode DSP engine (zero recordings, zero locks inside sample loops).
///
/// - Classic (`isHiRes == false`): Authentic BBC Micro SN76489-style square waves + LFSR noise.
/// - Hi-Res (`isHiRes == true`): Zero square waves — multi-harmonic diesel/turbine combustion,
///   Doppler-shifted spatial missile/saucer emitters, distance air-absorption LPF, FM metallic
///   transients, crystalline sonar radar, and cross-fed multi-tap canyon early reflections.
public final class SynthEngine {
    public let sampleRate: Float
    public var isHiRes: Bool = false
    public var soundEnabled: Bool = true
    public var musicEnabled: Bool = true
    public var engineThrottle: Float = 0.0   // 0...1 magnitude
    public var engineTurn: Float = 0.0       // 0...1 turn load
    public var isPlaying: Bool = false
    public var emitters = AudioEmitterState()

    // Shared oscillator / noise state
    private var lfsr: UInt32 = 0x7FFF_1234
    private var engPhase: Float = 0
    private var engPhaseSub: Float = 0
    private var engPhase2: Float = 0
    private var engFilter1: Float = 0     // 2-pole resonant LPF sweeping the full engine body
    private var engFilter2: Float = 0
    private var lpfState: Float = 0
    private var clinkEnv: Float = 0
    private var clinkPhase: Float = 0
    private var windState: Float = 0
    private var windState2: Float = 0
    private var musicPhase: Float = 0
    private var musicStepTimer: Float = 0
    private var musicStep: Int = 0
    private var prevTreadTick: Int = 0
    private var treadPos: Float = 0
    private var bbcNoiseHold: Float = 1.0
    private var bbcNoiseCounter: Int = 0
    private var smoothThrottle: Float = 0
    private var smoothTurn: Float = 0

    // Continuous spatial emitter phases
    private var missilePhase: Float = 0
    private var missilePhase2: Float = 0
    private var missileLFO: Float = 0
    private var saucerPhase: Float = 0
    private var saucerLFO: Float = 0
    private var superPhase: Float = 0
    private var superLpf: Float = 0

    // Multi-tap darkened stereo canyon reflection delay buffer (Hi-Res).
    private let delayLen: Int
    private var delayL: [Float]
    private var delayR: [Float]
    private var delayIdx: Int = 0
    private var fbFilterL: Float = 0
    private var fbFilterR: Float = 0
    private let tap1: Int
    private let tap2: Int
    private let tap3: Int

    private struct Voice {
        enum Kind {
            case playerCannon
            case enemyCannon
            case enemyTelegraph
            case explosion(big: Bool)
            case ricochet
            case radarPing(alert: Bool)
            case playerHit
            case enemyAlert
            case missileAlert
            case saucerSpawn
            case extraLife
            case gameOver
            case startGame
        }
        var kind: Kind
        var hiRes: Bool
        var age: Float = 0
        var duration: Float
        var pan: Float
        var gain: Float
        var airAlpha: Float = 1.0   // distance low-pass absorption coefficient
        var phase: Float = 0
        var phase2: Float = 0
        var filter: Float = 0
        var airFilter: Float = 0
        var lfsr: UInt32
    }

    private var voices: [Voice] = []
    private var voiceSeed: UInt32 = 0xACE1_BEEF

    public init(sampleRate: Float = 48_000) {
        self.sampleRate = sampleRate
        self.delayLen = max(16, Int(sampleRate * 0.46))
        self.delayL = [Float](repeating: 0, count: delayLen)
        self.delayR = [Float](repeating: 0, count: delayLen)
        self.tap1 = max(1, Int(sampleRate * 0.14))
        self.tap2 = max(1, Int(sampleRate * 0.29))
        self.tap3 = max(1, Int(sampleRate * 0.43))
    }

    @inline(__always)
    private static func nextWhiteNoise(_ state: inout UInt32) -> Float {
        state ^= state << 13
        state ^= state >> 17
        state ^= state << 5
        return Float(Int32(bitPattern: state)) / 2_147_483_648.0
    }

    @inline(__always)
    private static func square(_ phase: Float, duty: Float = 0.5) -> Float {
        let f = phase - floorf(phase)
        return f < duty ? 1.0 : -1.0
    }

    @inline(__always)
    private static func softSaw(_ phase: Float) -> Float {
        let x = phase * 2.0 * Float.pi
        return (sinf(x) + 0.5 * sinf(2 * x) + 0.30 * sinf(3 * x) + 0.18 * sinf(4 * x) + 0.10 * sinf(5 * x)) * 0.62
    }

    @inline(__always)
    private static func triangle(_ phase: Float) -> Float {
        let f = phase - floorf(phase)
        return f < 0.5 ? (f * 4.0 - 1.0) : (3.0 - f * 4.0)
    }

    @inline(__always)
    private static func richSaw(_ phase: Float) -> Float {
        // Full 12-harmonic band-limited sawtooth for thick, warm diesel growl through resonant LPF.
        let x = phase * 2.0 * Float.pi
        var s: Float = 0
        s += sinf(x)
        s += sinf(2 * x) * 0.500
        s += sinf(3 * x) * 0.333
        s += sinf(4 * x) * 0.250
        s += sinf(5 * x) * 0.200
        s += sinf(6 * x) * 0.167
        s += sinf(7 * x) * 0.143
        s += sinf(8 * x) * 0.125
        s += sinf(9 * x) * 0.111
        s += sinf(10 * x) * 0.100
        s += sinf(11 * x) * 0.091
        s += sinf(12 * x) * 0.083
        return s * 0.52
    }

    @inline(__always)
    private static func tanhfFast(_ x: Float) -> Float {
        let c = max(-3.0, min(3.0, x))
        let c2 = c * c
        return c * (27.0 + c2) / (27.0 + 9.0 * c2)
    }

    @inline(__always)
    private static func equalPowerPan(_ pan: Float) -> (Float, Float) {
        let a = (max(-1, min(1, pan)) + 1.0) * Float.pi * 0.25
        return (cosf(a), sinf(a))
    }

    @inline(__always)
    private static func distAtten(_ d: Float) -> Float {
        1.0 / (1.0 + max(0, d - 10.0) * 0.020)
    }

    @inline(__always)
    private static func airAbsorption(_ d: Float) -> Float {
        // Distant sounds lose treble naturally across the desert basin.
        max(0.14, 1.0 / (1.0 + max(0, d - 15.0) * 0.035))
    }

    public func trigger(_ event: SoundEvent) {
        guard soundEnabled else { return }
        voiceSeed = voiceSeed &* 1664525 &+ 1013904223
        let s = voiceSeed | 1
        switch event {
        case .playerCannon:
            voices.append(Voice(kind: .playerCannon, hiRes: isHiRes, duration: isHiRes ? 1.15 : 0.42, pan: 0, gain: 0.72, airAlpha: 1.0, lfsr: s))
        case let .enemyCannon(pan, distance):
            voices.append(Voice(kind: .enemyCannon, hiRes: isHiRes, duration: isHiRes ? 0.90 : 0.32, pan: pan, gain: 0.56 * Self.distAtten(distance), airAlpha: Self.airAbsorption(distance), lfsr: s))
        case let .enemyTelegraph(pan, distance):
            voices.append(Voice(kind: .enemyTelegraph, hiRes: isHiRes, duration: 0.24, pan: pan, gain: 0.30 * Self.distAtten(distance), airAlpha: Self.airAbsorption(distance * 0.5), lfsr: s))
        case .missileAlert:
            voices.append(Voice(kind: .missileAlert, hiRes: isHiRes, duration: 0.72, pan: 0, gain: 0.28, lfsr: s))
        case .saucerSpawn:
            voices.append(Voice(kind: .saucerSpawn, hiRes: isHiRes, duration: 0.95, pan: 0, gain: 0.24, lfsr: s))
        case .extraLife:
            voices.append(Voice(kind: .extraLife, hiRes: isHiRes, duration: 0.85, pan: 0, gain: 0.30, lfsr: s))
        case let .explosion(pan, distance, big):
            let dur: Float = isHiRes ? (big ? 2.25 : 0.95) : (big ? 1.05 : 0.42)
            let g: Float = (big ? 0.78 : 0.46) * Self.distAtten(distance)
            voices.append(Voice(kind: .explosion(big: big), hiRes: isHiRes, duration: dur, pan: pan, gain: g, airAlpha: Self.airAbsorption(distance), lfsr: s))
        case let .ricochet(pan, distance):
            voices.append(Voice(kind: .ricochet, hiRes: isHiRes, duration: isHiRes ? 0.45 : 0.16, pan: pan, gain: 0.34 * Self.distAtten(distance), airAlpha: Self.airAbsorption(distance * 0.7), lfsr: s))
        case let .radarPing(alert):
            voices.append(Voice(kind: .radarPing(alert: alert), hiRes: isHiRes, duration: isHiRes ? 0.28 : 0.10, pan: 0, gain: alert ? 0.20 : 0.13, lfsr: s))
        case .playerHit:
            voices.append(Voice(kind: .playerHit, hiRes: isHiRes, duration: isHiRes ? 1.45 : 0.75, pan: 0, gain: 0.80, airAlpha: 1.0, lfsr: s))
        case .enemyAlert:
            voices.append(Voice(kind: .enemyAlert, hiRes: isHiRes, duration: 0.52, pan: 0, gain: 0.22, lfsr: s))
        case .gameOver:
            voices.append(Voice(kind: .gameOver, hiRes: isHiRes, duration: 1.5, pan: 0, gain: 0.28, lfsr: s))
        case .startGame:
            voices.append(Voice(kind: .startGame, hiRes: isHiRes, duration: 0.55, pan: 0, gain: 0.24, lfsr: s))
        }
        if voices.count > 28 {
            voices.removeFirst(voices.count - 28)
        }
    }

    public func renderStereo(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, frames: Int) {
        let dt = 1.0 / sampleRate
        let twoPi = 2.0 * Float.pi
        let hiRes = self.isHiRes
        let playMusic = self.musicEnabled
        let playSound = self.soundEnabled
        let active = self.isPlaying
        let em = self.emitters

        for i in 0..<frames {
            var outL: Float = 0
            var outR: Float = 0
            var sendL: Float = 0
            var sendR: Float = 0

            smoothThrottle += (engineThrottle - smoothThrottle) * min(1, dt * 8.0)
            smoothTurn += (engineTurn - smoothTurn) * min(1, dt * 8.0)

            // 1. Continuous player tank engine.
            if playSound && active {
                if hiRes {
                    let load = min(1.0, smoothThrottle + smoothTurn * 0.52)
                    // Matching Web's rich sawtooth + sub-triangle diesel body swept by a 2-pole LPF!
                    let sawFreq: Float = 34.0 + load * 44.0
                    let subFreq: Float = 17.0 + load * 22.0
                    engPhase = fmodf(engPhase + sawFreq * dt, 1.0)
                    engPhaseSub = fmodf(engPhaseSub + subFreq * dt, 1.0)
                    engPhase2 = fmodf(engPhase2 + sawFreq * 1.5 * dt, 1.0)

                    let rawBody = Self.richSaw(engPhase) * 0.68
                        + Self.triangle(engPhaseSub) * 0.54
                        + sinf(engPhase2 * twoPi) * 0.10

                    // Filtered exhaust grit blended subtly into the swept filter.
                    let n = Self.nextWhiteNoise(&lfsr)
                    lpfState += (n - lpfState) * (0.04 + load * 0.08)
                    let engineIn = rawBody + lpfState * (0.18 + load * 0.26)

                    // Smooth 2-pole LPF opening from 180 Hz (idle rumble) to 420 Hz (full throttle growl).
                    let cutoffHz = 180.0 + load * 240.0
                    let fAlpha = min(0.45, (twoPi * cutoffHz) / sampleRate)
                    engFilter1 += (engineIn - engFilter1) * fAlpha
                    engFilter2 += (engFilter1 - engFilter2) * fAlpha

                    // Soft damped metallic tread thump (no harsh 1-sample DC click!).
                    treadPos += (0.4 + load * 8.5) * dt
                    let tIdx = Int(treadPos)
                    if tIdx != prevTreadTick {
                        prevTreadTick = tIdx
                        clinkEnv = min(1.0, load * 0.9)
                    }
                    clinkEnv *= expf(-dt * 42.0)
                    clinkPhase = fmodf(clinkPhase + 165.0 * dt, 1.0)
                    let tread = sinf(clinkPhase * twoPi) * clinkEnv * 0.042

                    let eng = engFilter2 * (0.20 + load * 0.12) + tread
                    outL += eng
                    outR += eng

                    if smoothTurn > 0.12 {
                        let servo = sinf(engPhase2 * twoPi * 3.8) * 0.016 * smoothTurn
                        outL += servo * 0.92
                        outR += servo * 1.08
                    }
                } else {
                    let load = min(1.0, smoothThrottle + smoothTurn * 0.5)
                    let baseFreq: Float = 40.0 + load * 38.0
                    engPhase = fmodf(engPhase + baseFreq * dt, 1.0)
                    engPhaseSub = fmodf(engPhaseSub + baseFreq * 0.5 * dt, 1.0)
                    bbcNoiseCounter += 1
                    if bbcNoiseCounter >= 14 {
                        bbcNoiseCounter = 0
                        bbcNoiseHold = Self.nextWhiteNoise(&lfsr) >= 0 ? 1.0 : -1.0
                    }
                    let sq1 = Self.square(engPhase, duty: 0.42 + load * 0.12)
                    let sq2 = Self.square(engPhaseSub, duty: 0.35)
                    let eng = (sq1 * 0.52 + sq2 * 0.32 + bbcNoiseHold * 0.16) * (0.068 + load * 0.036)
                    outL += eng
                    outR += eng
                }
            }

            // 2. Continuous spatialized enemy emitters (Doppler missile, saucer shimmer, supertank rumble).
            if playSound && active {
                if em.missileActive {
                    let att = Self.distAtten(em.missileDistance)
                    let (pl, pr) = Self.equalPowerPan(em.missilePan)
                    // Doppler shift from approach velocity (+1 approaching raises pitch!).
                    let doppler = 1.0 + max(-0.22, min(0.28, em.missileApproach * 0.18))
                    let prox = max(0, 1.0 - em.missileDistance / 110.0)
                    missileLFO = fmodf(missileLFO + (3.2 + prox * 6.5) * dt, 1.0)
                    if hiRes {
                        let baseF = (210.0 + prox * 150.0) * doppler
                        missilePhase = fmodf(missilePhase + baseF * dt, 1.0)
                        missilePhase2 = fmodf(missilePhase2 + baseF * 1.49 * dt, 1.0)
                        let pulse = 0.65 + 0.35 * sinf(missileLFO * twoPi)
                        let howl = (Self.softSaw(missilePhase) * 0.48 + sinf(missilePhase2 * twoPi) * 0.38) * pulse
                        let s = howl * 0.18 * att
                        outL += s * pl
                        outR += s * pr
                        sendL += s * pl * 0.22
                        sendR += s * pr * 0.22
                    } else {
                        let f1 = 155.0 * doppler
                        let f2 = 232.0 * doppler
                        missilePhase = fmodf(missilePhase + f1 * dt, 1.0)
                        missilePhase2 = fmodf(missilePhase2 + f2 * dt, 1.0)
                        let buzz = (Self.square(missilePhase, duty: 0.4) + Self.square(missilePhase2, duty: 0.5)) * 0.042 * att
                        outL += buzz * pl
                        outR += buzz * pr
                    }
                }

                if em.saucerActive {
                    let att = Self.distAtten(em.saucerDistance)
                    let (pl, pr) = Self.equalPowerPan(em.saucerPan)
                    saucerLFO = fmodf(saucerLFO + 2.8 * dt, 1.0)
                    let wob = sinf(saucerLFO * twoPi)
                    if hiRes {
                        let f = 310.0 + wob * 42.0
                        saucerPhase = fmodf(saucerPhase + f * dt, 1.0)
                        let shimmer = (sinf(saucerPhase * twoPi) * 0.55 + sinf(saucerPhase * 1.5 * twoPi) * 0.30 + sinf(saucerPhase * 2.01 * twoPi) * 0.15)
                        let s = shimmer * 0.11 * att
                        outL += s * pl
                        outR += s * pr
                        sendL += s * pl * 0.35
                        sendR += s * pr * 0.35
                    } else {
                        let f = 390.0 + wob * 95.0
                        saucerPhase = fmodf(saucerPhase + f * dt, 1.0)
                        let s = Self.square(saucerPhase) * 0.036 * att
                        outL += s * pl
                        outR += s * pr
                    }
                }

                if hiRes && em.supertankActive && em.supertankDistance < 95 {
                    let att = Self.distAtten(em.supertankDistance)
                    let (pl, pr) = Self.equalPowerPan(em.supertankPan)
                    superPhase = fmodf(superPhase + 46.0 * dt, 1.0)
                    let raw = Self.softSaw(superPhase) * 0.6 + sinf(superPhase * 0.5 * twoPi) * 0.4
                    superLpf += (raw - superLpf) * 0.09
                    let s = superLpf * 0.095 * att
                    outL += s * pl
                    outR += s * pr
                }
            }

            // 3. F4 Music / Atmosphere (warm evolving dusk desert wind + volcanic rumble or classic BBC arpeggio).
            if playMusic {
                if hiRes {
                    let wn = Self.nextWhiteNoise(&lfsr)
                    windState += (wn - windState) * 0.007
                    windState2 += (windState - windState2) * 0.015
                    musicPhase = fmodf(musicPhase + 55.0 * dt, 1.0)
                    let padMod = 0.72 + 0.28 * sinf(musicPhase * 0.012 * twoPi)
                    let drone = (sinf(musicPhase * twoPi) * 0.028 + sinf(musicPhase * 1.498 * twoPi) * 0.016) * padMod
                    let wind = windState2 * (active ? 0.068 : 0.115)
                    outL += drone * 0.88 + wind * 1.12
                    outR += drone * 1.12 + wind * 0.88
                } else if !active {
                    musicStepTimer += dt
                    if musicStepTimer >= 0.24 {
                        musicStepTimer -= 0.24
                        musicStep = (musicStep + 1) % 8
                    }
                    let notes: [Float] = [110, 130.8, 164.8, 130.8, 98, 130.8, 146.8, 164.8]
                    musicPhase = fmodf(musicPhase + notes[musicStep] * dt, 1.0)
                    let env = max(0, 1.0 - musicStepTimer * 3.8)
                    let arp = Self.square(musicPhase, duty: 0.5) * env * 0.036
                    outL += arp
                    outR += arp
                }
            }

            // 4. Active one-shot SFX voices (with distance low-pass air absorption).
            if playSound && !voices.isEmpty {
                var idx = 0
                while idx < voices.count {
                    var v = voices[idx]
                    var s = renderVoice(&v, dt: dt, twoPi: twoPi)
                    if v.hiRes && v.airAlpha < 0.99 {
                        v.airFilter += (s - v.airFilter) * v.airAlpha
                        s = v.airFilter
                    }
                    let (panL, panR) = Self.equalPowerPan(v.pan)
                    let vl = s * panL * v.gain
                    let vr = s * panR * v.gain
                    outL += vl
                    outR += vr
                    if v.hiRes {
                        switch v.kind {
                        case .playerCannon, .enemyCannon, .explosion, .playerHit, .radarPing, .saucerSpawn:
                            sendL += vl * 0.34
                            sendR += vr * 0.34
                        default:
                            break
                        }
                    }
                    v.age += dt
                    if v.age >= v.duration {
                        voices.remove(at: idx)
                    } else {
                        voices[idx] = v
                        idx += 1
                    }
                }
            }

            // 5. Cross-fed multi-tap darkened stereo canyon reflection network (Hi-Res).
            if hiRes {
                let i1 = (delayIdx + delayLen - tap1) % delayLen
                let i2 = (delayIdx + delayLen - tap2) % delayLen
                let i3 = (delayIdx + delayLen - tap3) % delayLen
                let refL = delayL[i1] * 0.52 + delayR[i2] * 0.34 + delayL[i3] * 0.22
                let refR = delayR[i1] * 0.50 + delayL[i2] * 0.36 + delayR[i3] * 0.22
                fbFilterL += (refL - fbFilterL) * 0.28
                fbFilterR += (refR - fbFilterR) * 0.28
                delayL[delayIdx] = sendL + fbFilterR * 0.30
                delayR[delayIdx] = sendR + fbFilterL * 0.30
                delayIdx = (delayIdx + 1) % delayLen
                outL += fbFilterL * 0.34
                outR += fbFilterR * 0.34
            }

            left[i] = Self.tanhfFast(outL) * 0.88
            right[i] = Self.tanhfFast(outR) * 0.88
        }
    }

    private func renderVoice(_ v: inout Voice, dt: Float, twoPi: Float) -> Float {
        let t = v.age / max(v.duration, 0.001)
        let n = Self.nextWhiteNoise(&v.lfsr)

        switch v.kind {
        case .playerCannon, .enemyCannon:
            if v.hiRes {
                let isPlayer: Bool
                if case .playerCannon = v.kind { isPlayer = true } else { isPlayer = false }
                let fStart: Float = isPlayer ? 148.0 : 122.0
                let freq = 26.0 + (fStart - 26.0) * expf(-v.age * 16.0)
                v.phase = fmodf(v.phase + freq * dt, 1.0)
                let thump = sinf(v.phase * twoPi) * expf(-v.age * 6.5) * 0.85
                v.phase2 = fmodf(v.phase2 + 280.0 * dt, 1.0)
                let clang = sinf(v.phase2 * twoPi + sinf(v.phase2 * twoPi * 2.71) * 1.4) * expf(-v.age * 18.0) * 0.26
                let alpha = max(0.02, 0.65 * expf(-v.age * 5.2))
                v.filter += (n - v.filter) * alpha
                let blast = v.filter * expf(-v.age * 4.2) * 0.95
                return thump + clang + blast
            } else {
                let freq = 58.0 + 260.0 * expf(-v.age * 18.0)
                v.phase = fmodf(v.phase + freq * dt, 1.0)
                let env = expf(-v.age * 8.5)
                let stepped = n >= 0 ? Float(1.0) : Float(-1.0)
                return (Self.square(v.phase) * 0.52 + stepped * 0.48) * env * 0.55
            }

        case .enemyTelegraph:
            if v.hiRes {
                let f = 620.0 + t * 280.0
                v.phase = fmodf(v.phase + f * dt, 1.0)
                return (sinf(v.phase * twoPi) + 0.28 * sinf(v.phase * 2.0 * twoPi)) * sinf(min(1, t * 4) * Float.pi * 0.5) * (1 - t) * 0.55
            } else {
                let f = 740.0 + t * 240.0
                v.phase = fmodf(v.phase + f * dt, 1.0)
                return Self.square(v.phase) * (1 - t) * 0.36
            }

        case .missileAlert:
            let sweep = sinf(v.age * 18.0) * 140.0
            let f: Float = v.hiRes ? (520.0 + sweep) : (640.0 + sweep)
            v.phase = fmodf(v.phase + f * dt, 1.0)
            let env = (1.0 - t * 0.35)
            if v.hiRes {
                return (Self.softSaw(v.phase) * 0.5 + sinf(v.phase * twoPi) * 0.4) * env * 0.45
            }
            return Self.square(v.phase, duty: 0.38) * env * 0.34

        case .saucerSpawn:
            let wobble = sinf(v.age * 11.0) * 110.0
            let f: Float = 440.0 + wobble
            v.phase = fmodf(v.phase + f * dt, 1.0)
            let env = sinf(t * Float.pi)
            if v.hiRes {
                return (sinf(v.phase * twoPi) + 0.35 * sinf(v.phase * 1.5 * twoPi)) * env * 0.55
            }
            return Self.square(v.phase) * env * 0.34

        case .extraLife:
            let step = min(3, Int(v.age / 0.16))
            let notes: [Float] = [523.25, 659.25, 783.99, 1046.5]
            v.phase = fmodf(v.phase + notes[step] * dt, 1.0)
            let env = expf(-fmodf(v.age, 0.16) * 7.5)
            if v.hiRes {
                return (sinf(v.phase * twoPi) + 0.32 * sinf(v.phase * 2 * twoPi)) * env * 0.58
            }
            return Self.square(v.phase) * env * 0.38

        case let .explosion(big):
            if v.hiRes {
                let decay: Float = big ? 1.85 : 4.2
                let alpha = max(0.015, (big ? 0.42 : 0.6) * expf(-v.age * (big ? 1.2 : 3.2)))
                v.filter += (n - v.filter) * alpha
                let subF = 24.0 + 48.0 * expf(-v.age * 4.5)
                v.phase = fmodf(v.phase + subF * dt, 1.0)
                let sub = sinf(v.phase * twoPi) * expf(-v.age * (big ? 2.1 : 5.0)) * 0.68
                let crackle = (n > 0.92 ? n * 0.55 : 0) * expf(-v.age * 2.8)
                return (v.filter * 1.15 + sub + crackle) * expf(-v.age * decay * 0.65)
            } else {
                let decay: Float = big ? 2.7 : 6.2
                let quant = n >= 0 ? Float(1.0) : Float(-1.0)
                return quant * expf(-v.age * decay) * 0.48
            }

        case .ricochet:
            if v.hiRes {
                let freq = 1480.0 - t * 620.0
                v.phase = fmodf(v.phase + freq * dt, 1.0)
                return sinf(v.phase * twoPi + sinf(v.phase * twoPi * 1.9) * 1.8) * expf(-v.age * 9.5) * 0.55
            } else {
                let freq = 1120.0 - t * 680.0
                v.phase = fmodf(v.phase + freq * dt, 1.0)
                return Self.square(v.phase) * expf(-v.age * 16.0) * 0.36
            }

        case let .radarPing(alert):
            if v.hiRes {
                let f: Float = alert ? 1175.0 : 880.0
                v.phase = fmodf(v.phase + f * dt, 1.0)
                let bell = sinf(v.phase * twoPi) + 0.25 * sinf(v.phase * 2.0 * twoPi)
                return bell * sinf(min(1, v.age * 120) * Float.pi * 0.5) * expf(-v.age * 11.5) * 0.45
            } else {
                let f: Float = alert ? 1320.0 : 980.0
                v.phase = fmodf(v.phase + f * dt, 1.0)
                return Self.square(v.phase) * (1.0 - t) * 0.32
            }

        case .playerHit:
            if v.hiRes {
                let subF = 28.0 + 70.0 * expf(-v.age * 6.0)
                v.phase = fmodf(v.phase + subF * dt, 1.0)
                v.filter += (n - v.filter) * 0.14
                return (sinf(v.phase * twoPi) * 0.72 + v.filter * 0.9) * expf(-v.age * 2.4)
            } else {
                let freq = 180.0 - t * 130.0
                v.phase = fmodf(v.phase + freq * dt, 1.0)
                return (Self.square(v.phase) * 0.5 + (n >= 0 ? 0.5 : -0.5)) * (1.0 - t) * 0.52
            }

        case .enemyAlert:
            let step = min(2, Int(v.age / 0.15))
            let freqs: [Float] = v.hiRes ? [392, 523.25, 659.25] : [330, 440, 330]
            v.phase = fmodf(v.phase + freqs[step] * dt, 1.0)
            let local = fmodf(v.age, 0.15)
            let env = expf(-local * 14.0)
            if v.hiRes {
                return (sinf(v.phase * twoPi) + 0.3 * sinf(v.phase * 2 * twoPi)) * env * 0.45
            }
            return Self.square(v.phase) * env * 0.35

        case .startGame:
            let step = min(2, Int(v.age / 0.12))
            let freqs: [Float] = [261.6, 329.6, 392.0]
            v.phase = fmodf(v.phase + freqs[step] * dt, 1.0)
            let env = expf(-fmodf(v.age, 0.12) * 8.0) * (1.0 - t * 0.35)
            if v.hiRes {
                return (sinf(v.phase * twoPi) + 0.35 * sinf(v.phase * 2 * twoPi)) * env * 0.45
            }
            return Self.square(v.phase) * env * 0.35

        case .gameOver:
            let step = min(3, Int(v.age / 0.32))
            let freqs: [Float] = [293.6, 261.6, 220.0, 174.6]
            v.phase = fmodf(v.phase + freqs[step] * dt, 1.0)
            let env = expf(-fmodf(v.age, 0.32) * 3.5)
            if v.hiRes {
                return (sinf(v.phase * twoPi) + 0.25 * sinf(v.phase * 1.5 * twoPi)) * env * 0.45
            }
            return Self.square(v.phase) * env * 0.35
        }
    }
}
