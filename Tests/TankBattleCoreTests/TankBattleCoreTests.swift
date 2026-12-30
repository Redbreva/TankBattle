import TankBattleCore
import XCTest

final class TankBattleCoreTests: XCTestCase {
    func testModernDriveMovesForwardAndTurns() {
        let sim = Simulation()
        sim.startNewGame()
        sim.driveMode = .modern
        let startZ = sim.player.z
        let startH = sim.player.heading

        var input = PlayerInput()
        input.throttle = 1.0
        for _ in 0..<45 { sim.step(dt: Simulation.fixedDT, input: input) }
        XCTAssertGreaterThan(sim.player.z, startZ + 3.0)

        input.throttle = 0
        input.steer = 1.0
        for _ in 0..<30 { sim.step(dt: Simulation.fixedDT, input: input) }
        XCTAssertNotEqual(sim.player.heading, startH, accuracy: 0.02)
    }

    func testClassicDualTreadPivot() {
        let sim = Simulation()
        sim.startNewGame()
        sim.driveMode = .classic
        let startH = sim.player.heading

        var input = PlayerInput()
        input.leftTread = 1.0
        input.rightTread = -1.0
        for _ in 0..<30 { sim.step(dt: Simulation.fixedDT, input: input) }
        XCTAssertGreaterThan(sim.player.heading - startH, 0.15)
    }

    func testObstacleCollisionResolvesSmoothly() {
        let world = WorldMap()
        let obs = world.obstacles[0]
        var x = obs.x + 0.5
        var z = obs.z
        let hit = world.resolveCircle(x: &x, z: &z, radius: 2.6)
        XCTAssertTrue(hit)
        XCTAssertGreaterThanOrEqual(hypotf(x - obs.x, z - obs.z), obs.radius + 2.59)
    }

    func testPlayerCannonDestroysEnemyAndScores() {
        let sim = Simulation()
        sim.startNewGame()
        sim.player.x = 0
        sim.player.z = 0
        sim.player.heading = 0
        sim.enemies = [EnemyTank(id: 99, kind: .tank, x: 0, z: 32, heading: Float.pi)]
        sim.enemies[0].fireCooldown = 99

        var fire = PlayerInput()
        fire.firePressed = true
        sim.step(dt: Simulation.fixedDT, input: fire)
        XCTAssertEqual(sim.shells.count, 1)

        // Advance until shell hits enemy tank.
        for _ in 0..<45 { sim.step(dt: Simulation.fixedDT, input: PlayerInput()) }
        XCTAssertEqual(sim.score, 1000)
        XCTAssertEqual(sim.kills, 1)
    }

    func testSinglePlayerShellLimit() {
        let sim = Simulation()
        sim.startNewGame()
        var fire = PlayerInput()
        fire.firePressed = true
        sim.step(dt: Simulation.fixedDT, input: fire)
        sim.step(dt: Simulation.fixedDT, input: fire)
        XCTAssertEqual(sim.shells.filter(\.fromPlayer).count, 1)
    }

    func testBBCRendererDrawsNonBlankFrame() {
        let sim = Simulation()
        sim.startNewGame()
        let renderer = BBCRenderer()
        renderer.render(sim: sim)
        let nonBlack = renderer.buffer.pixels.filter { ($0 & 0x00FF_FFFF) != 0 }.count
        XCTAssertGreaterThan(nonBlack, 800)
    }

    func testSynthEngineBothModesProduceValidAudio() {
        for hiRes in [false, true] {
            let synth = SynthEngine(sampleRate: 48_000)
            synth.isHiRes = hiRes
            synth.isPlaying = true
            synth.engineThrottle = 0.6
            synth.trigger(.playerCannon)
            synth.trigger(.radarPing(alert: true))

            var l = [Float](repeating: 0, count: 4096)
            var r = [Float](repeating: 0, count: 4096)
            l.withUnsafeMutableBufferPointer { lb in
                r.withUnsafeMutableBufferPointer { rb in
                    synth.renderStereo(left: lb.baseAddress!, right: rb.baseAddress!, frames: 4096)
                }
            }
            var sumSq: Float = 0
            for i in 0..<4096 {
                XCTAssertFalse(l[i].isNaN || l[i].isInfinite)
                XCTAssertFalse(r[i].isNaN || r[i].isInfinite)
                XCTAssertLessThanOrEqual(abs(l[i]), 1.0)
                XCTAssertLessThanOrEqual(abs(r[i]), 1.0)
                sumSq += l[i] * l[i]
            }
            let rms = sqrtf(sumSq / 4096)
            XCTAssertGreaterThan(rms, 0.01)
            XCTAssertLessThan(rms, 0.9)
        }
    }

    func testEnemyTelegraphsBeforeFiring() {
        let sim = Simulation()
        sim.startNewGame()
        sim.player.x = 0
        sim.player.z = 0
        sim.player.heading = 0
        sim.player.invulnerableTimer = 0
        var enemy = EnemyTank(id: 50, kind: .tank, x: 0, z: 50, heading: Float.pi)
        enemy.fireCooldown = 0
        sim.enemies = [enemy]

        sim.step(dt: Simulation.fixedDT, input: PlayerInput())
        XCTAssertGreaterThan(sim.enemies[0].telegraphTimer, 0.4)
        XCTAssertTrue(sim.shells.isEmpty, "Enemy must telegraph before firing a shell")
    }

    func testSaucerHitAndExtraLifeThreshold() {
        let sim = Simulation()
        sim.startNewGame()
        sim.score = 12_000
        sim.lives = 3
        sim.player.x = 0
        sim.player.z = 0
        sim.player.heading = 0
        var saucer = EnemyTank(id: 77, kind: .saucer, x: 0, z: 28, heading: Float.pi * 0.5)
        saucer.y = 4.6
        saucer.speed = 0
        sim.enemies = [saucer]
        // Aim shell directly at saucer height.
        sim.shells = [Shell(x: 0, y: 4.5, z: 22, vx: 0, vy: 0, vz: 80, fromPlayer: true)]

        for _ in 0..<10 { sim.step(dt: Simulation.fixedDT, input: PlayerInput()) }
        XCTAssertEqual(sim.score, 17_000)
        XCTAssertEqual(sim.lives, 4)
    }

    func testHighScoreInitialsEntrySubmission() {
        let sim = Simulation()
        sim.startNewGame()
        sim.score = 9000
        sim.kills = 6
        sim.mode = .enteringInitials
        sim.submitInitials("mb7!")
        XCTAssertEqual(sim.mode, .gameOver)
        XCTAssertEqual(sim.highScores.first?.name, "MB7")
        XCTAssertEqual(sim.highScores.first?.score, 9000)
    }

    func testIncomingThreatBearingDetectsApproachingShell() {
        let sim = Simulation()
        sim.startNewGame()
        sim.player.x = 0
        sim.player.z = 0
        sim.player.heading = 0
        sim.shells = [Shell(x: 0, y: 2.0, z: 45, vx: 0, vy: 0, vz: -42, fromPlayer: false)]
        XCTAssertNotNil(sim.incomingThreatBearing)
    }

    func testScreenShakeDecaysOnGameOver() {
        let sim = Simulation()
        sim.startNewGame()
        sim.mode = .gameOver
        sim.player.screenShake = 1.0
        sim.player.hitFlash = 1.0
        for _ in 0..<45 { sim.step(dt: Simulation.fixedDT, input: PlayerInput()) }
        XCTAssertEqual(sim.player.screenShake, 0, accuracy: 0.001)
        XCTAssertEqual(sim.player.hitFlash, 0, accuracy: 0.001)
    }

    func testExplosionSpawnsBouncingDebrisChunks() {
        let sim = Simulation()
        sim.startNewGame()
        sim.player.x = 0; sim.player.z = 0; sim.player.heading = 0
        sim.enemies = [EnemyTank(id: 99, kind: .tank, x: 0, z: 24, heading: Float.pi)]
        sim.enemies[0].fireCooldown = 99
        var fire = PlayerInput(); fire.firePressed = true
        sim.step(dt: Simulation.fixedDT, input: fire)
        for _ in 0..<35 { sim.step(dt: Simulation.fixedDT, input: PlayerInput()) }
        XCTAssertFalse(sim.debris.isEmpty)
        for d in sim.debris {
            XCTAssertGreaterThanOrEqual(d.y, 0.0)
        }
    }

    func testPlayerShellKeepsMovingDuringRespawnAfterHit() {
        let sim = Simulation()
        sim.startNewGame()
        sim.player.x = 0; sim.player.z = 0; sim.player.heading = 0
        sim.enemies = [EnemyTank(id: 99, kind: .tank, x: 0, z: 45, heading: Float.pi)]
        sim.enemies[0].fireCooldown = 99
        sim.shells = [Shell(x: 0, y: 2.0, z: 18, vx: 0, vy: 0, vz: 90, fromPlayer: true)]
        sim.respawnTimer = 1.2

        sim.step(dt: Simulation.fixedDT, input: PlayerInput())
        XCTAssertGreaterThan(sim.shells[0].z, 19.0, "Mid-air player shell must not freeze during respawn")
    }

    func testTightHitboxRejectsFiveDegreeMiss() {
        let sim = Simulation()
        sim.startNewGame()
        sim.player.x = 0; sim.player.z = 0
        sim.player.heading = 0.087 // ~5 degrees right of target
        sim.enemies = [EnemyTank(id: 99, kind: .tank, x: 0, z: 45, heading: Float.pi)]
        sim.enemies[0].fireCooldown = 99

        var fire = PlayerInput(); fire.firePressed = true
        sim.step(dt: Simulation.fixedDT, input: fire)
        for _ in 0..<45 { sim.step(dt: Simulation.fixedDT, input: PlayerInput()) }
        XCTAssertEqual(sim.score, 0, "A shot 5 degrees off-center at 45m should miss")
    }

    func testSpatialEmitterPanningMatchesSide() {
        let synthLeft = SynthEngine(sampleRate: 48_000)
        synthLeft.isHiRes = true
        synthLeft.isPlaying = true
        synthLeft.musicEnabled = false
        synthLeft.emitters.missileActive = true
        synthLeft.emitters.missilePan = -0.95
        synthLeft.emitters.missileDistance = 20
        synthLeft.emitters.missileApproach = 0.9

        var l = [Float](repeating: 0, count: 4096)
        var r = [Float](repeating: 0, count: 4096)
        l.withUnsafeMutableBufferPointer { lb in
            r.withUnsafeMutableBufferPointer { rb in
                synthLeft.renderStereo(left: lb.baseAddress!, right: rb.baseAddress!, frames: 4096)
            }
        }
        let rmsL = sqrtf(l.reduce(0) { $0 + $1 * $1 } / 4096)
        let rmsR = sqrtf(r.reduce(0) { $0 + $1 * $1 } / 4096)
        XCTAssertGreaterThan(rmsL, rmsR * 1.15, "Left-side missile should push left channel clearly above right even over centered engine")
    }

    func testAllVoicesAndCanyonEchoStayCleanAndBounded() {
        for hiRes in [false, true] {
            let synth = SynthEngine(sampleRate: 48_000)
            synth.isHiRes = hiRes
            synth.isPlaying = true
            synth.engineThrottle = 0.8
            synth.engineTurn = 0.5
            synth.emitters.missileActive = true
            synth.emitters.missilePan = 0.6
            synth.emitters.missileDistance = 30
            synth.emitters.saucerActive = true
            synth.emitters.saucerPan = -0.7
            synth.emitters.saucerDistance = 42
            synth.emitters.supertankActive = true
            synth.emitters.supertankPan = 0.2
            synth.emitters.supertankDistance = 35
            synth.trigger(.playerCannon)
            synth.trigger(.enemyTelegraph(pan: -0.5, distance: 35))
            synth.trigger(.missileAlert)
            synth.trigger(.saucerSpawn)
            synth.trigger(.extraLife)
            synth.trigger(.explosion(pan: 0.4, distance: 40, big: true))
            synth.trigger(.ricochet(pan: -0.3, distance: 28))

            let n = 24_000 // 0.5s — exercises full multi-tap canyon echo loop!
            var l = [Float](repeating: 0, count: n)
            var r = [Float](repeating: 0, count: n)
            l.withUnsafeMutableBufferPointer { lb in
                r.withUnsafeMutableBufferPointer { rb in
                    synth.renderStereo(left: lb.baseAddress!, right: rb.baseAddress!, frames: n)
                }
            }
            for i in 0..<n {
                XCTAssertFalse(l[i].isNaN || l[i].isInfinite)
                XCTAssertFalse(r[i].isNaN || r[i].isInfinite)
                XCTAssertLessThanOrEqual(abs(l[i]), 0.92)
                XCTAssertLessThanOrEqual(abs(r[i]), 0.92)
            }
        }
    }

    func testSaucerAvoidsObstaclesAndNeverClips() {
        let sim = Simulation()
        sim.startNewGame()
        sim.player.invulnerableTimer = 100
        // Aim a saucer directly at the pyramid at (-26, 38) and the monolith at (4, 96).
        for obs in [sim.world.obstacles[0], sim.world.obstacles[4]] {
            var saucer = EnemyTank(id: 99, kind: .saucer, x: obs.x - 45, z: obs.z, heading: Float.pi * 0.5)
            saucer.speed = 11.5
            saucer.y = 4.8
            sim.enemies = [saucer]
            var exited = false
            for _ in 0..<600 {
                sim.step(dt: 1.0 / 60.0, input: PlayerInput())
                if let s = sim.enemies.first(where: { $0.id == 99 }) {
                    for o in sim.world.obstacles {
                        let d = hypotf(s.x - o.x, s.z - o.z)
                        XCTAssertGreaterThanOrEqual(d, o.radius + s.radius - 0.01, "Saucer clipped obstacle at (\(o.x), \(o.z))")
                    }
                    if s.x > obs.x + 25 {
                        exited = true
                        break
                    }
                } else {
                    exited = true
                    break
                }
            }
            XCTAssertTrue(exited, "Saucer should smoothly pass around obstacle at (\(obs.x), \(obs.z))")
        }
    }
}
