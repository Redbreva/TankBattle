import Foundation

/// Deterministic LCG so unit tests and snapshots are repeatable.
public struct SeededRNG: Sendable {
    private var state: UInt64

    public init(seed: UInt64 = 0x1984_B8C5_4A3D_0001) {
        self.state = seed
    }

    public mutating func nextUInt64() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return state
    }

    public mutating func nextFloat() -> Float {
        Float(nextUInt64() >> 40) / Float(1 << 24)
    }

    public mutating func range(_ lo: Float, _ hi: Float) -> Float {
        lo + (hi - lo) * nextFloat()
    }
}

/// Pure-Swift simulation for Tank Battle (fixed 60 Hz step, zero AppKit/Metal dependency).
public final class Simulation {
    public static let fixedDT: Float = 1.0 / 60.0
    public static let playerCannonSpeed: Float = 94.0
    public static let enemyCannonSpeed: Float = 42.0   // Dodgeable by pivoting or reversing!
    public static let maxPlayerSpeed: Float = 20.5
    public static let maxPlayerReverse: Float = 13.0
    public static let maxTurnRate: Float = 1.42        // Responsive tank handling
    public static let radarRange: Float = 165.0
    public static let extraLifeInterval: Int = 15_000

    public var mode: GameMode = .title
    public var driveMode: DriveMode = .modern
    public var world = WorldMap()
    public var player = PlayerTank()
    public var enemies: [EnemyTank] = []
    public var shells: [Shell] = []
    public var explosions: [ExplosionEvent] = []
    public var puffs: [DustPuff] = []
    public var debris: [DebrisChunk] = []

    public var score: Int = 0
    public var highScore: Int = 5000
    public var lives: Int = 3
    public var kills: Int = 0
    public var time: Float = 0
    public var radarAngle: Float = 0
    public var radarPingTimer: Float = 0
    public var respawnTimer: Float = 0
    public var enemyRespawnTimer: Float = 0
    public var saucerCooldown: Float = 22.0
    public var hitFreezeTimer: Float = 0
    public var nextExtraLifeScore: Int = extraLifeInterval
    public var extraLifeBannerTimer: Float = 0
    public var statusMessage: String = ""
    public var statusMessageTimer: Float = 0

    public var pendingInitials: String = ""
    public var onHighScoresChanged: (([HighScoreEntry]) -> Void)?

    public var pendingSounds: [SoundEvent] = []
    private var rng = SeededRNG()
    private var nextExplosionID = 1
    private var nextEnemyID = 1
    private var lastDustStep: Float = 0

    public var highScores: [HighScoreEntry] = [
        HighScoreEntry(name: "BBC", score: 5000, kills: 5),
        HighScoreEntry(name: "ACE", score: 3000, kills: 3),
        HighScoreEntry(name: "TANK", score: 1000, kills: 1),
    ]

    public var isGameActive: Bool {
        mode == .playing || mode == .paused
    }

    public var hasActiveMissile: Bool {
        enemies.contains(where: { $0.alive && $0.kind == .missile })
    }

    public var hasActiveSaucer: Bool {
        enemies.contains(where: { $0.alive && $0.kind == .saucer })
    }

    /// Relative angle (-pi...pi) of nearest approaching enemy threat (shell or missile), if inside warning corridor.
    public var incomingThreatBearing: Float? {
        var bestDist: Float = 999
        var bestAngle: Float?
        for s in shells where !s.fromPlayer {
            let dx = s.x - player.x
            let dz = s.z - player.z
            let d = hypotf(dx, dz)
            guard d < 88, d > 1 else { continue }
            // Dot shell velocity with vector toward player to verify it's heading towards us.
            let spd = max(hypotf(s.vx, s.vz), 0.1)
            let toward = (-dx * s.vx - dz * s.vz) / (d * spd)
            if toward > 0.72 && d < bestDist {
                bestDist = d
                bestAngle = WorldMap.wrapAngle(atan2f(dx, dz) - player.heading)
            }
        }
        for e in enemies where e.alive && e.kind == .missile {
            let dx = e.x - player.x
            let dz = e.z - player.z
            let d = hypotf(dx, dz)
            if d < 105 && d < bestDist {
                bestDist = d
                bestAngle = WorldMap.wrapAngle(atan2f(dx, dz) - player.heading)
            }
        }
        return bestAngle
    }

    public init() {
        setupTitleShowcase()
    }

    /// Arranges a live, readable battlefield scene behind the title screen.
    public func setupTitleShowcase() {
        player = PlayerTank()
        player.x = 0
        player.z = 0
        player.heading = 0.08
        shells.removeAll()
        explosions.removeAll()
        puffs.removeAll()
        debris.removeAll()
        enemies = [
            EnemyTank(id: nextEnemyID, kind: .tank, x: -9, z: 54, heading: Float.pi * 0.88)
        ]
        nextEnemyID += 1
        radarAngle = 0
        radarPingTimer = 1.4
        statusMessage = ""
        statusMessageTimer = 0
    }

    public func startNewGame() {
        mode = .playing
        score = 0
        lives = 3
        kills = 0
        respawnTimer = 0
        enemyRespawnTimer = 0
        saucerCooldown = rng.range(18, 28)
        hitFreezeTimer = 0
        nextExtraLifeScore = Self.extraLifeInterval
        extraLifeBannerTimer = 0
        statusMessage = "WAVE 1"
        statusMessageTimer = 2.0
        pendingInitials = ""
        player = PlayerTank()
        player.x = 0
        player.z = -12
        player.heading = 0
        player.invulnerableTimer = 2.4
        shells.removeAll()
        explosions.removeAll()
        puffs.removeAll()
        debris.removeAll()
        enemies.removeAll()
        pendingSounds.append(.startGame)
        spawnPrimaryEnemy(initialAngleBias: 0.16)
        radarPingTimer = 0.85
    }

    public func endToTitle() {
        mode = .title
        setupTitleShowcase()
    }

    public func togglePause() {
        if mode == .playing { mode = .paused }
        else if mode == .paused { mode = .playing }
    }

    public func drainSounds() -> [SoundEvent] {
        guard !pendingSounds.isEmpty else { return [] }
        let out = pendingSounds
        pendingSounds.removeAll(keepingCapacity: true)
        return out
    }

    public func qualifiesForHighScore(_ s: Int) -> Bool {
        guard s > 0 else { return false }
        if highScores.count < 5 { return true }
        return s > (highScores.last?.score ?? 0)
    }

    public func submitInitials(_ raw: String) {
        let clean = raw.uppercased().filter { $0.isLetter || $0.isNumber }.prefix(4)
        let name = clean.isEmpty ? "ACE" : String(clean)
        highScores.append(HighScoreEntry(name: name, score: score, kills: kills))
        highScores.sort { $0.score > $1.score }
        if highScores.count > 5 { highScores = Array(highScores.prefix(5)) }
        if let top = highScores.first?.score, top > highScore { highScore = top }
        onHighScoresChanged?(highScores)
        mode = .gameOver
    }

    public func step(dt: Float, input: PlayerInput) {
        let clampedDT = min(max(dt, 0), 0.05)
        time += clampedDT

        // Gentle idle showcase on the title screen so the live backdrop feels alive.
        if mode == .title || mode == .highScores || mode == .controls || mode == .briefing {
            radarAngle = fmodf(radarAngle + clampedDT * 2.2, Float.pi * 2)
            player.heading = 0.08 + sinf(time * 0.22) * 0.18
            if !enemies.isEmpty {
                var tank = enemies[0]
                tank.heading = Float.pi * 0.88 + sinf(time * 0.35) * 0.25
                tank.turretYaw = tank.heading + sinf(time * 0.5) * 0.18
                enemies[0] = tank
            }
            updateEffects(dt: clampedDT)
            return
        }

        if mode == .paused {
            return
        }

        if mode == .gameOver || mode == .enteringInitials {
            player.screenShake = max(0, player.screenShake - clampedDT * 2.4)
            player.hitFlash = max(0, player.hitFlash - clampedDT * 2.2)
            player.muzzleFlash = max(0, player.muzzleFlash - clampedDT * 10.0)
            player.recoil = max(0, player.recoil - clampedDT * 4.0)
            updateEffects(dt: clampedDT)
            return
        }

        // Playing
        if statusMessageTimer > 0 { statusMessageTimer -= clampedDT }
        if extraLifeBannerTimer > 0 { extraLifeBannerTimer -= clampedDT }

        if hitFreezeTimer > 0 {
            hitFreezeTimer -= clampedDT
            updateShells(dt: clampedDT)
            updateEffects(dt: clampedDT)
            return
        }

        radarAngle = fmodf(radarAngle + clampedDT * 3.1, Float.pi * 2)
        updateRadarPing(dt: clampedDT)

        if respawnTimer > 0 {
            respawnTimer -= clampedDT
            // Keep world & mid-air shells live so nothing freezes when you're hit!
            player.screenShake = max(0, player.screenShake - clampedDT * 2.6)
            player.hitFlash = max(0, player.hitFlash - clampedDT * 2.4)
            player.muzzleFlash = max(0, player.muzzleFlash - clampedDT * 10.0)
            player.recoil = max(0, player.recoil - clampedDT * 4.0)
            updateEnemies(dt: clampedDT)
            updateShells(dt: clampedDT)
            updateEffects(dt: clampedDT)
            if respawnTimer <= 0 {
                player.x = 0
                player.z = 0
                player.speed = 0
                player.turnRate = 0
                player.hitFlash = 0
                player.invulnerableTimer = 2.4
                shells.removeAll(where: { !$0.fromPlayer })
                enemies.removeAll(where: { $0.kind == .missile && hypotf($0.x - player.x, $0.z - player.z) < 60 })
                if !hasPrimaryGroundEnemy() {
                    spawnPrimaryEnemy(initialAngleBias: 0.45)
                }
            }
            return
        }

        updatePlayer(dt: clampedDT, input: input)
        updateEnemies(dt: clampedDT)
        updateShells(dt: clampedDT)
        updateEffects(dt: clampedDT)

        // Bonus flying saucer drifts across the battlefield periodically.
        saucerCooldown -= clampedDT
        if saucerCooldown <= 0 && !hasActiveSaucer {
            spawnSaucer()
            saucerCooldown = rng.range(26, 40)
        }

        if !hasPrimaryGroundEnemy() {
            enemyRespawnTimer -= clampedDT
            if enemyRespawnTimer <= 0 {
                spawnPrimaryEnemy(initialAngleBias: nil)
            }
        }
    }

    private func hasPrimaryGroundEnemy() -> Bool {
        enemies.contains(where: { $0.alive && ($0.kind == .tank || $0.kind == .supertank || $0.kind == .missile) })
    }

    private func updateRadarPing(dt: Float) {
        let nearest = nearestEnemyDistance()
        let interval: Float
        let alert: Bool
        if hasActiveMissile || (nearest ?? 999) < 55 {
            interval = 0.50
            alert = true
        } else if (nearest ?? 999) < 115 {
            interval = 0.98
            alert = false
        } else {
            interval = 1.55
            alert = false
        }
        radarPingTimer -= dt
        if radarPingTimer <= 0 {
            radarPingTimer = interval
            pendingSounds.append(.radarPing(alert: alert))
        }
    }

    public func nearestEnemyDistance() -> Float? {
        var best: Float?
        for e in enemies where e.alive && e.kind != .saucer {
            let d = hypotf(e.x - player.x, e.z - player.z)
            if best == nil || d < best! { best = d }
        }
        return best
    }

    private func updatePlayer(dt: Float, input: PlayerInput) {
        var targetLeft: Float
        var targetRight: Float
        switch driveMode {
        case .classic:
            targetLeft = max(-1, min(1, input.leftTread))
            targetRight = max(-1, min(1, input.rightTread))
        case .modern:
            let th = max(-1, min(1, input.throttle))
            let st = max(-1, min(1, input.steer))
            targetLeft = max(-1, min(1, th + st * 0.9))
            targetRight = max(-1, min(1, th - st * 0.9))
        }

        let response: Float = 8.2
        player.leftTrackSpeed += (targetLeft - player.leftTrackSpeed) * min(1, dt * response)
        player.rightTrackSpeed += (targetRight - player.rightTrackSpeed) * min(1, dt * response)

        let avg = 0.5 * (player.leftTrackSpeed + player.rightTrackSpeed)
        let diff = player.leftTrackSpeed - player.rightTrackSpeed

        let desiredSpeed = avg >= 0 ? avg * Self.maxPlayerSpeed : avg * Self.maxPlayerReverse
        let prevSpeed = player.speed
        player.speed += (desiredSpeed - player.speed) * min(1, dt * 8.5)
        player.turnRate = diff * 0.5 * Self.maxTurnRate * (driveMode == .modern ? 1.15 : 1.0)
        player.heading = WorldMap.wrapAngle(player.heading + player.turnRate * dt)

        player.x += sinf(player.heading) * player.speed * dt
        player.z += cosf(player.heading) * player.speed * dt
        var px = player.x
        var pz = player.z
        let pr = player.radius
        if world.resolveCircle(x: &px, z: &pz, radius: pr) {
            player.speed *= 0.45
        }
        player.x = px
        player.z = pz

        for e in enemies where e.alive && e.kind != .saucer {
            let dx = player.x - e.x
            let dz = player.z - e.z
            let minD = player.radius + e.radius
            let d2 = dx * dx + dz * dz
            if d2 < minD * minD {
                if e.kind == .missile && player.invulnerableTimer <= 0 {
                    enemies.removeAll(where: { $0.id == e.id })
                    handlePlayerHit()
                    return
                }
                let d = sqrtf(max(d2, 0.001))
                player.x = e.x + (dx / d) * minD
                player.z = e.z + (dz / d) * minD
                player.speed *= 0.35
            }
        }

        let accel = (player.speed - prevSpeed) / max(dt, 0.001)
        let targetPitch = max(-0.045, min(0.045, -accel * 0.0013))
        player.pitchRock += (targetPitch - player.pitchRock) * min(1, dt * 9.0)
        player.treadPhase += (abs(player.leftTrackSpeed) + abs(player.rightTrackSpeed)) * 2.5 * dt

        player.recoil = max(0, player.recoil - dt * 4.2)
        player.muzzleFlash = max(0, player.muzzleFlash - dt * 11.0)
        player.screenShake = max(0, player.screenShake - dt * 3.5)
        player.hitFlash = max(0, player.hitFlash - dt * 2.6)
        player.reloadCooldown = max(0, player.reloadCooldown - dt)
        player.invulnerableTimer = max(0, player.invulnerableTimer - dt)

        lastDustStep += abs(player.speed) * dt
        if lastDustStep > 4.2 {
            lastDustStep = 0
            let bx = player.x - player.forwardX * 3.2
            let bz = player.z - player.forwardZ * 3.2
            for side: Float in [-1.5, 1.5] {
                puffs.append(DustPuff(
                    x: bx + player.rightX * side + rng.range(-0.3, 0.3),
                    y: 0.4,
                    z: bz + player.rightZ * side + rng.range(-0.3, 0.3),
                    vx: rng.range(-0.9, 0.9),
                    vy: rng.range(0.6, 1.5),
                    vz: rng.range(-0.9, 0.9),
                    duration: rng.range(0.9, 1.5),
                    size: rng.range(1.2, 2.2),
                    isFire: false
                ))
            }
        }

        // Classic rule: 1 live player shell at a time.
        let hasPlayerShell = shells.contains(where: { $0.fromPlayer })
        if input.firePressed && !hasPlayerShell && player.reloadCooldown <= 0 {
            let muzzleDist: Float = 4.6
            let sx = player.x + player.forwardX * muzzleDist
            let sz = player.z + player.forwardZ * muzzleDist
            shells.append(Shell(
                x: sx, y: 1.95, z: sz,
                vx: player.forwardX * Self.playerCannonSpeed,
                vy: 0.32,
                vz: player.forwardZ * Self.playerCannonSpeed,
                fromPlayer: true,
                life: 3.1
            ))
            player.recoil = 1.0
            player.muzzleFlash = 1.0
            player.pitchRock += 0.032
            player.screenShake = max(player.screenShake, 0.36)
            player.reloadCooldown = 0.22
            pendingSounds.append(.playerCannon)
            puffs.append(DustPuff(
                x: sx, y: 2.0, z: sz,
                vx: player.forwardX * 4.5, vy: 0.8, vz: player.forwardZ * 4.5,
                duration: 0.65, size: 1.5, isFire: false
            ))
        }
    }

    private func spawnPrimaryEnemy(initialAngleBias: Float?) {
        // Choose wave enemy type with smooth escalation.
        let kind: EnemyKind
        if kills >= 2 && kills % 4 == 2 {
            kind = .missile
        } else if kills >= 3 && kills % 3 == 0 {
            kind = .supertank
        } else {
            kind = .tank
        }

        var bestX: Float = 0
        var bestZ: Float = 76
        for attempt in 0..<28 {
            let baseAngle: Float
            if let bias = initialAngleBias, attempt < 6 {
                baseAngle = player.heading + bias + rng.range(-0.20, 0.20)
            } else {
                baseAngle = rng.range(-Float.pi, Float.pi)
            }
            let minD: Float = kind == .missile ? 96 : 78
            let maxD: Float = kind == .missile ? 132 : 124
            let dist = rng.range(minD, maxD)
            let cx = player.x + sinf(baseAngle) * dist
            let cz = player.z + cosf(baseAngle) * dist
            if abs(cx) > WorldMap.arenaHalfSize - 18 || abs(cz) > WorldMap.arenaHalfSize - 18 { continue }
            if world.obstacles.contains(where: { hypotf($0.x - cx, $0.z - cz) < $0.radius + 9 }) { continue }
            bestX = cx
            bestZ = cz
            break
        }

        // Start slightly angled away on early tanks so player gets a fair first beat.
        let facePlayer = atan2f(player.x - bestX, player.z - bestZ)
        let angleOff: Float = (kind == .tank && kills < 2) ? rng.range(0.5, 1.0) * (rng.nextFloat() < 0.5 ? -1 : 1) : 0
        var tank = EnemyTank(id: nextEnemyID, kind: kind, x: bestX, z: bestZ, heading: WorldMap.wrapAngle(facePlayer + angleOff))
        let ramp = min(1.0, Float(kills) / 10.0)
        tank.fireCooldown = kind == .supertank ? (2.8 - ramp * 0.7) : (3.6 - ramp * 0.9)
        nextEnemyID += 1
        enemies.append(tank)

        switch kind {
        case .missile:
            pendingSounds.append(.missileAlert)
            statusMessage = "MISSILE INBOUND!"
            statusMessageTimer = 2.0
        case .supertank:
            pendingSounds.append(.enemyAlert)
            statusMessage = "SUPERTANK!"
            statusMessageTimer = 1.8
        case .tank:
            pendingSounds.append(.enemyAlert)
        case .saucer:
            break
        }
    }

    private func spawnSaucer() {
        let side: Float = rng.nextFloat() < 0.5 ? -1 : 1
        let startX = side * 125
        var startZ = max(-95, min(95, player.z + rng.range(48, 88)))
        for obs in world.obstacles {
            let minDist = obs.radius + 8.0
            if hypotf(startX - obs.x, startZ - obs.z) < minDist {
                startZ = obs.z + (startZ >= obs.z ? minDist : -minDist)
            }
        }
        startZ = max(-95, min(95, startZ))
        var saucer = EnemyTank(id: nextEnemyID, kind: .saucer, x: startX, z: startZ, heading: side < 0 ? Float.pi * 0.5 : -Float.pi * 0.5)
        saucer.speed = 11.5
        saucer.y = 4.8
        nextEnemyID += 1
        enemies.append(saucer)
        pendingSounds.append(.saucerSpawn)
        statusMessage = "BONUS SAUCER"
        statusMessageTimer = 2.0
    }

    private func updateEnemies(dt: Float) {
        let ramp = min(1.0, Float(kills) / 10.0)
        var survived: [EnemyTank] = []

        for var e in enemies where e.alive {
            if e.kind == .saucer {
                // Peaceful bonus target gliding across the arena while steering smoothly around cover.
                let dirX: Float = sinf(e.heading) >= 0 ? 1 : -1
                var steerZ: Float = 0
                for obs in world.obstacles {
                    let clearance = obs.radius + e.radius + 4.5
                    let aheadX = (obs.x - e.x) * dirX
                    let dz = e.z - obs.z
                    if aheadX > -clearance && aheadX < clearance + 16 && abs(dz) < clearance + 6 {
                        let weight = max(0, 1 - max(0, aheadX) / (clearance + 16))
                        let side: Float = dz == 0 ? (e.id % 2 == 0 ? 1 : -1) : (dz > 0 ? 1 : -1)
                        steerZ += side * (0.4 + weight * 1.4)
                    }
                }
                let vx = dirX * e.speed
                let vz = max(-e.speed * 0.9, min(e.speed * 0.9, steerZ * e.speed))
                e.x += vx * dt
                e.z += vz * dt
                // Hard separation from obstacles so the saucer never clips through cover meshes.
                for obs in world.obstacles {
                    let minDist = obs.radius + e.radius + 0.5
                    let dx = e.x - obs.x
                    let dz = e.z - obs.z
                    let d2 = dx * dx + dz * dz
                    if d2 < minDist * minDist {
                        let d = sqrtf(max(d2, 0.0001))
                        e.x = obs.x + (dx / d) * minDist
                        e.z = obs.z + (dz / d) * minDist
                    }
                }
                e.z = max(-WorldMap.arenaHalfSize + 18, min(WorldMap.arenaHalfSize - 18, e.z))
                e.y = 4.8 + sinf(time * 2.4 + Float(e.id)) * 0.65
                e.treadPhase += dt * 3.0
                if abs(e.x) > WorldMap.arenaHalfSize - 6 {
                    continue // slipped away off-arena
                }
                survived.append(e)
                continue
            }

            if e.kind == .missile {
                // Classic zig-zagging homing missile — shoot it down before it reaches you!
                let dx = player.x - e.x
                let dz = player.z - e.z
                let dist = max(hypotf(dx, dz), 0.001)
                let baseAng = atan2f(dx, dz)
                let weave = sinf(time * 3.6 + Float(e.id)) * 0.34
                let desired = WorldMap.wrapAngle(baseAng + (dist > 26 ? weave : 0))
                let delta = WorldMap.wrapAngle(desired - e.heading)
                e.heading = WorldMap.wrapAngle(e.heading + max(-1.55 * dt, min(1.55 * dt, delta)))
                e.turretYaw = e.heading
                let spd: Float = 15.5 + ramp * 3.5
                e.x += sinf(e.heading) * spd * dt
                e.z += cosf(e.heading) * spd * dt
                e.y = 1.6 + sinf(time * 8.0) * 0.25
                e.treadPhase += dt * 5.0

                // Missiles detonate on obstacle contact!
                if world.obstacleHit(x: e.x, y: 1.5, z: e.z) {
                    spawnExplosion(x: e.x, y: 1.6, z: e.z, scale: 0.9, big: true)
                    enemyRespawnTimer = 2.0
                    continue
                }
                survived.append(e)
                continue
            }

            // Tank / Supertank AI with fair telegraphing!
            e.recoil = max(0, e.recoil - dt * 3.0)
            e.fireCooldown = max(0, e.fireCooldown - dt)
            e.aiTimer -= dt

            let dx = player.x - e.x
            let dz = player.z - e.z
            let dist = max(hypotf(dx, dz), 0.001)
            let angleToPlayer = atan2f(dx, dz)
            let canSee = !world.isBlocked(ax: e.x, az: e.z, bx: player.x, bz: player.z, padding: 0.4)

            // Active pre-fire telegraph countdown (enemy stops & glows before shooting).
            if e.telegraphTimer > 0 {
                e.telegraphTimer -= dt
                e.speed *= max(0, 1 - dt * 7.0)
                if e.telegraphTimer <= 0 && canSee && player.invulnerableTimer <= 0 {
                    let muzzleDist: Float = 4.6
                    let sx = e.x + sinf(e.heading) * muzzleDist
                    let sz = e.z + cosf(e.heading) * muzzleDist
                    let shellSpd = e.kind == .supertank ? Self.enemyCannonSpeed * 1.24 : Self.enemyCannonSpeed
                    // Gentle early-wave aim spread so player can read & dodge shots.
                    let maxSpread: Float = e.kind == .supertank ? (0.09 - ramp * 0.04) : (0.14 - ramp * 0.07)
                    let shotAngle = e.heading + rng.range(-maxSpread, maxSpread)
                    shells.append(Shell(
                        x: sx, y: 1.9, z: sz,
                        vx: sinf(shotAngle) * shellSpd,
                        vy: 0.2,
                        vz: cosf(shotAngle) * shellSpd,
                        fromPlayer: false,
                        life: 3.6
                    ))
                    e.recoil = 1.0
                    e.fireCooldown = e.kind == .supertank
                        ? rng.range(2.8 - ramp * 0.6, 4.0 - ramp * 0.7)
                        : rng.range(3.5 - ramp * 0.8, 5.2 - ramp * 1.0)
                    let (pan, d) = spatial(x: e.x, z: e.z)
                    pendingSounds.append(.enemyCannon(pan: pan, distance: d))
                    puffs.append(DustPuff(
                        x: sx, y: 1.9, z: sz,
                        vx: sinf(e.heading) * 3.0, vy: 0.9, vz: cosf(e.heading) * 3.0,
                        duration: 0.65, size: 1.4, isFire: false
                    ))
                }
                survived.append(e)
                continue
            }

            if e.aiTimer <= 0 {
                if canSee && dist < 118 && e.fireCooldown <= 0.6 {
                    e.aiState = .aimAndFire
                    e.aiTimer = rng.range(1.2, 2.0)
                } else if !canSee || dist < 38 {
                    e.aiState = .flank
                    let side: Float = rng.nextFloat() < 0.5 ? -1 : 1
                    e.targetX = e.x + cosf(angleToPlayer) * side * 38
                    e.targetZ = e.z - sinf(angleToPlayer) * side * 38
                    e.aiTimer = rng.range(1.8, 3.0)
                } else {
                    e.aiState = .approach
                    e.aiTimer = rng.range(1.5, 2.8)
                }
            }

            let desiredSpeed: Float
            let desiredHeading: Float
            let maxSpeed: Float = e.kind == .supertank ? (10.5 + ramp * 2.0) : (7.0 + ramp * 1.6)
            let maxTurn: Float = e.kind == .supertank ? (1.05 + ramp * 0.25) : (0.72 + ramp * 0.22)

            switch e.aiState {
            case .aimAndFire:
                desiredHeading = angleToPlayer
                desiredSpeed = 0
            case .flank:
                desiredHeading = atan2f(e.targetX - e.x, e.targetZ - e.z)
                desiredSpeed = maxSpeed * 0.9
            case .approach, .patrol:
                desiredHeading = angleToPlayer
                desiredSpeed = dist > 52 ? maxSpeed : maxSpeed * 0.35
            }

            let deltaAngle = WorldMap.wrapAngle(desiredHeading - e.heading)
            let stepTurn = max(-maxTurn * dt, min(maxTurn * dt, deltaAngle))
            e.heading = WorldMap.wrapAngle(e.heading + stepTurn)
            e.turretYaw = e.heading
            e.speed += (desiredSpeed - e.speed) * min(1, dt * 4.5)
            e.x += sinf(e.heading) * e.speed * dt
            e.z += cosf(e.heading) * e.speed * dt
            var ex = e.x
            var ez = e.z
            let er = e.radius
            if world.resolveCircle(x: &ex, z: &ez, radius: er) {
                e.x = ex
                e.z = ez
                e.aiState = .flank
                e.aiTimer = 1.3
                e.targetX = e.x - dz / dist * 32
                e.targetZ = e.z + dx / dist * 32
            } else {
                e.x = ex
                e.z = ez
            }
            e.treadPhase += abs(e.speed) * 0.55 * dt

            // Begin telegraph when locked on with clear LOS.
            let aimError = abs(WorldMap.wrapAngle(angleToPlayer - e.heading))
            if canSee && aimError < 0.14 && e.fireCooldown <= 0 && dist < 122 && player.invulnerableTimer <= 0 {
                e.telegraphTimer = e.kind == .supertank ? 0.50 : 0.68
                let (pan, d) = spatial(x: e.x, z: e.z)
                pendingSounds.append(.enemyTelegraph(pan: pan, distance: d))
            }

            survived.append(e)
        }

        enemies = survived
    }

    private func updateShells(dt: Float) {
        var survivors: [Shell] = []
        for var s in shells {
            s.x += s.vx * dt
            s.y += s.vy * dt
            s.z += s.vz * dt
            s.vy -= 1.05 * dt
            s.life -= dt

            if s.life <= 0 || s.y <= 0.05 || abs(s.x) > WorldMap.arenaHalfSize || abs(s.z) > WorldMap.arenaHalfSize {
                spawnExplosion(x: s.x, y: max(0.5, s.y), z: s.z, scale: 0.45, big: false)
                continue
            }

            if world.obstacleHit(x: s.x, y: s.y, z: s.z) {
                let (pan, d) = spatial(x: s.x, z: s.z)
                pendingSounds.append(.ricochet(pan: pan, distance: d))
                spawnExplosion(x: s.x, y: s.y, z: s.z, scale: 0.55, big: false)
                continue
            }

            if s.fromPlayer {
                var hitEnemy = false
                for i in enemies.indices where enemies[i].alive {
                    let e = enemies[i]
                    // True-silhouette hitboxes so aiming feels crisp & rewarding.
                    let hitR: Float
                    switch e.kind {
                    case .tank:      hitR = e.radius * 0.88
                    case .supertank: hitR = e.radius * 0.90
                    case .missile:   hitR = e.radius * 0.85
                    case .saucer:    hitR = e.radius + 0.55
                    }
                    let maxY: Float = e.kind == .saucer ? 8.2 : 3.4
                    if hypotf(s.x - e.x, s.z - e.z) < hitR && s.y >= 0.0 && s.y <= maxY {
                        enemies[i].alive = false
                        let pts: Int
                        switch e.kind {
                        case .tank:      pts = 1000
                        case .missile:   pts = 2000
                        case .supertank: pts = 3000
                        case .saucer:    pts = 5000
                        }
                        addScore(pts)
                        if e.kind != .saucer {
                            kills += 1
                            enemyRespawnTimer = 2.2
                        } else {
                            statusMessage = "SAUCER +5000"
                            statusMessageTimer = 2.0
                        }
                        spawnExplosion(x: e.x, y: max(1.8, e.y), z: e.z, scale: e.kind == .saucer ? 1.8 : 1.5, big: true)
                        player.screenShake = max(player.screenShake, 0.42)
                        hitEnemy = true
                        break
                    }
                }
                if hitEnemy { continue }
            } else if player.invulnerableTimer <= 0 && respawnTimer <= 0 {
                if hypotf(s.x - player.x, s.z - player.z) < player.radius + 0.5 && s.y < 4.2 {
                    handlePlayerHit()
                    continue
                }
            }

            survivors.append(s)
        }
        shells = survivors
        enemies.removeAll(where: { !$0.alive })
    }

    private func addScore(_ pts: Int) {
        score += pts
        if score > highScore { highScore = score }
        if score >= nextExtraLifeScore {
            nextExtraLifeScore += Self.extraLifeInterval
            if lives < 5 {
                lives += 1
                extraLifeBannerTimer = 2.6
                statusMessage = "EXTRA TANK!"
                statusMessageTimer = 2.4
                pendingSounds.append(.extraLife)
            }
        }
    }

    private func handlePlayerHit() {
        lives -= 1
        player.hitFlash = 1.0
        player.screenShake = 1.0
        player.crackLevel = min(3, 3 - lives)
        hitFreezeTimer = 0.08
        pendingSounds.append(.playerHit)
        spawnExplosion(x: player.x, y: 1.5, z: player.z, scale: 1.2, big: true)

        if lives <= 0 {
            pendingSounds.append(.gameOver)
            if qualifiesForHighScore(score) {
                pendingInitials = ""
                mode = .enteringInitials
            } else {
                mode = .gameOver
            }
        } else {
            respawnTimer = 1.35
        }
    }

    private func spawnExplosion(x: Float, y: Float, z: Float, scale: Float, big: Bool) {
        explosions.append(ExplosionEvent(id: nextExplosionID, x: x, y: y, z: z, duration: big ? 1.45 : 0.65, scale: scale))
        nextExplosionID += 1
        let (pan, d) = spatial(x: x, z: z)
        pendingSounds.append(.explosion(pan: pan, distance: d, big: big))

        let count = big ? 22 : 7
        for j in 0..<count {
            let a = rng.range(0, Float.pi * 2)
            let spd = rng.range(1.5, big ? 16.0 : 6.0) * scale
            let isFire = j < count * 3 / 5
            puffs.append(DustPuff(
                x: x + rng.range(-0.6, 0.6),
                y: y + rng.range(0, 0.8),
                z: z + rng.range(-0.6, 0.6),
                vx: cosf(a) * spd,
                vy: rng.range(2.5, big ? 14.0 : 5.5) * scale,
                vz: sinf(a) * spd,
                duration: isFire ? rng.range(0.35, 0.85) : rng.range(1.1, 2.2),
                size: (isFire ? rng.range(1.8, 3.6) : rng.range(2.2, 4.4)) * scale,
                isFire: isFire
            ))
        }
        // Tumbling 3D metal debris chunks with bounce.
        let chunkCount = big ? 14 : 4
        for j in 0..<chunkCount {
            let a = rng.range(0, Float.pi * 2)
            let spd = rng.range(5.0, big ? 22.0 : 10.0) * scale
            debris.append(DebrisChunk(
                x: x + rng.range(-0.8, 0.8),
                y: y + rng.range(0.2, 1.2),
                z: z + rng.range(-0.8, 0.8),
                vx: cosf(a) * spd,
                vy: rng.range(7.0, big ? 20.0 : 9.0) * scale,
                vz: sinf(a) * spd,
                rotX: rng.range(0, Float.pi * 2),
                rotY: rng.range(0, Float.pi * 2),
                spinX: rng.range(-8, 8),
                spinY: rng.range(-8, 8),
                duration: rng.range(1.8, 3.2),
                size: (big ? rng.range(0.32, 0.82) : rng.range(0.18, 0.34)) * scale,
                isHot: j < chunkCount / 3
            ))
        }
    }

    private func updateEffects(dt: Float) {
        explosions = explosions.compactMap { var e = $0; e.age += dt; return e.age < e.duration ? e : nil }
        puffs = puffs.compactMap {
            var p = $0
            p.age += dt
            guard p.age < p.duration else { return nil }
            p.x += p.vx * dt
            p.y = max(0.2, p.y + p.vy * dt)
            p.z += p.vz * dt
            p.vx *= max(0, 1 - dt * 1.9)
            p.vz *= max(0, 1 - dt * 1.9)
            p.vy += (p.isFire ? 2.5 : 1.1) * dt
            p.size += (p.isFire ? 1.8 : 2.6) * dt
            return p
        }
        if puffs.count > 240 {
            puffs.removeFirst(puffs.count - 240)
        }
        debris = debris.compactMap {
            var d = $0
            d.age += dt
            guard d.age < d.duration else { return nil }
            d.vy -= 26.0 * dt
            d.x += d.vx * dt
            d.y += d.vy * dt
            d.z += d.vz * dt
            d.rotX += d.spinX * dt
            d.rotY += d.spinY * dt
            if d.y < d.size * 0.4 {
                d.y = d.size * 0.4
                d.vy = abs(d.vy) * 0.34
                d.vx *= 0.62
                d.vz *= 0.62
                d.spinX *= 0.55
                d.spinY *= 0.55
            }
            return d
        }
        if debris.count > 120 {
            debris.removeFirst(debris.count - 120)
        }
    }

    /// Relative stereo pan (-1 left ... +1 right) and distance from player tank.
    public func spatial(x: Float, z: Float) -> (pan: Float, distance: Float) {
        let dx = x - player.x
        let dz = z - player.z
        let dist = max(hypotf(dx, dz), 1.0)
        let rightDot = (dx * player.rightX + dz * player.rightZ) / dist
        return (max(-1, min(1, rightDot)), dist)
    }
}
