import Foundation

/// Authentic 1984 BBC Micro green + red on black wireframe renderer.
public final class BBCRenderer {
    public static let width = 512
    public static let height = 384

    public var buffer = PixelBuffer(width: width, height: height)

    // Classic arcade/BBC gel-overlay phosphor palette
    private let bg = PixelBuffer.rgba(0, 0, 0)
    private let greenBright = PixelBuffer.rgba(60, 255, 110)
    private let greenMid = PixelBuffer.rgba(30, 195, 76)
    private let greenDim = PixelBuffer.rgba(14, 96, 40)
    private let redBright = PixelBuffer.rgba(255, 58, 52)
    private let redDim = PixelBuffer.rgba(150, 28, 24)
    private let whiteFlash = PixelBuffer.rgba(235, 255, 225)
    private let amber = PixelBuffer.rgba(255, 195, 65)

    private let horizonY = 186
    private let focalLength: Float = 380.0
    private let cameraHeight: Float = 2.15

    public init() {}

    public func render(sim: Simulation) {
        buffer.clear(bg)

        let p = sim.player
        // Camera shake + pitch rock
        let shakeX = sim.player.screenShake > 0 ? sinf(sim.time * 67) * sim.player.screenShake * 6.0 : 0
        let shakeY = sim.player.screenShake > 0 ? cosf(sim.time * 59) * sim.player.screenShake * 5.0 : 0
        let pitchOff = p.pitchRock * 280.0 + shakeY
        let hy = Int(Float(horizonY) + pitchOff)

        // Subtle scan-band ground grid for strong sense of BBC motion speed.
        drawGroundGrid(player: p, horizonY: hy, shakeX: shakeX)

        // Mountain & volcano skyline horizon.
        drawHorizon(sim: sim, horizonY: hy, shakeX: shakeX)

        // Obstacles (pyramids, cubes, monoliths).
        for obs in sim.world.obstacles {
            drawObstacle(obs, player: p, horizonY: hy, shakeX: shakeX)
        }

        // Enemies.
        for e in sim.enemies where e.alive {
            drawEnemyTank(e, player: p, horizonY: hy, shakeX: shakeX)
        }

        // Shells.
        for s in sim.shells {
            drawShell(s, player: p, horizonY: hy, shakeX: shakeX)
        }

        // Explosions (classic exploding wireframe shards).
        for ex in sim.explosions {
            drawExplosion(ex, player: p, horizonY: hy, shakeX: shakeX)
        }

        // Cracked windscreen effect after taking hits.
        if p.crackLevel > 0 || p.hitFlash > 0.25 {
            drawCracks(level: max(p.crackLevel, p.hitFlash > 0.25 ? 1 : 0))
        }

        // Muzzle flash edge glint.
        if p.muzzleFlash > 0.15 {
            let cx = Self.width / 2 + Int(shakeX)
            let r = Int(14 + p.muzzleFlash * 22)
            buffer.line(cx - r, hy + 46, cx + r, hy + 46, whiteFlash)
            buffer.line(cx, hy + 46 - r / 2, cx, hy + 46 + r / 2, whiteFlash)
        }

        // Playing/Paused HUD overlay: crisp BBC gunsight, radar scanner, score/high/lives.
        if sim.mode == .playing || sim.mode == .paused || sim.mode == .gameOver || sim.mode == .enteringInitials {
            let enemyInSights = isEnemyCentered(sim: sim)
            drawReticle(cx: Self.width / 2 + Int(shakeX), cy: hy, locked: enemyInSights)
            drawRadar(sim: sim)
            drawHUD(sim: sim)
        }

        if p.hitFlash > 0.55 {
            // Brief red perimeter flash on hit.
            buffer.fillRect(0, 0, Self.width, 6, redBright)
            buffer.fillRect(0, Self.height - 6, Self.width, 6, redBright)
            buffer.fillRect(0, 0, 6, Self.height, redBright)
            buffer.fillRect(Self.width - 6, 0, 6, Self.height, redBright)
        }
    }

    private func project(wx: Float, wy: Float, wz: Float, player: PlayerTank, horizonY: Int, shakeX: Float) -> (x: Float, y: Float, z: Float)? {
        let dx = wx - player.x
        let dz = wz - player.z
        let rx = dx * player.rightX + dz * player.rightZ
        let rz = dx * player.forwardX + dz * player.forwardZ
        guard rz > 1.2 else { return nil }
        let sy = wy - cameraHeight
        let inv = focalLength / rz
        let sx = Float(Self.width) * 0.5 + rx * inv + shakeX
        let py = Float(horizonY) - sy * inv
        return (sx, py, rz)
    }

    private func drawLine3D(
        _ a: (Float, Float, Float),
        _ b: (Float, Float, Float),
        player: PlayerTank,
        horizonY: Int,
        shakeX: Float,
        color: UInt32
    ) {
        let dax = a.0 - player.x, daz = a.2 - player.z
        let dbx = b.0 - player.x, dbz = b.2 - player.z
        var ax = dax * player.rightX + daz * player.rightZ
        var az = dax * player.forwardX + daz * player.forwardZ
        var ay = a.1 - cameraHeight
        var bx = dbx * player.rightX + dbz * player.rightZ
        var bz = dbx * player.forwardX + dbz * player.forwardZ
        var by = b.1 - cameraHeight

        let near: Float = 1.4
        if az < near && bz < near { return }
        if az < near {
            let t = (near - az) / (bz - az)
            ax += (bx - ax) * t
            ay += (by - ay) * t
            az = near
        } else if bz < near {
            let t = (near - bz) / (az - bz)
            bx += (ax - bx) * t
            by += (ay - by) * t
            bz = near
        }

        let px0 = Float(Self.width) * 0.5 + (ax * focalLength / az) + shakeX
        let py0 = Float(horizonY) - (ay * focalLength / az)
        let px1 = Float(Self.width) * 0.5 + (bx * focalLength / bz) + shakeX
        let py1 = Float(horizonY) - (by * focalLength / bz)

        // Coarse viewport reject.
        if (px0 < -120 && px1 < -120) || (px0 > Float(Self.width) + 120 && px1 > Float(Self.width) + 120) { return }
        if (py0 < -120 && py1 < -120) || (py0 > Float(Self.height) + 120 && py1 > Float(Self.height) + 120) { return }

        buffer.line(Int(px0), Int(py0), Int(px1), Int(py1), color)
    }

    private func drawGroundGrid(player: PlayerTank, horizonY: Int, shakeX: Float) {
        // Horizontal horizon base line.
        buffer.line(0, horizonY, Self.width - 1, horizonY, greenDim)

        // Sparse forward dashes/grid lines giving crisp BBC speed cues.
        let spacing: Float = 24
        let baseX = floorf(player.x / spacing) * spacing
        let baseZ = floorf(player.z / spacing) * spacing
        for iz in -5...5 {
            for ix in -5...5 {
                let gx = baseX + Float(ix) * spacing
                let gz = baseZ + Float(iz) * spacing
                drawLine3D((gx - 1.2, 0, gz), (gx + 1.2, 0, gz), player: player, horizonY: horizonY, shakeX: shakeX, color: greenDim)
                drawLine3D((gx, 0, gz - 1.2), (gx, 0, gz + 1.2), player: player, horizonY: horizonY, shakeX: shakeX, color: greenDim)
            }
        }
    }

    private func drawHorizon(sim: Simulation, horizonY: Int, shakeX: Float) {
        let ring = sim.world.horizon
        let n = ring.count
        let halfW = Float(Self.width) * 0.5
        let hScale: Float = 82.0

        func screenPoint(_ v: MountainVertex) -> (x: Float, y: Float, visible: Bool) {
            let d = WorldMap.wrapAngle(v.angle - sim.player.heading)
            let sx = halfW + tanf(d) * focalLength * 0.85 + shakeX
            let sy = Float(horizonY) - v.height * hScale
            return (sx, sy, abs(d) < 1.15)
        }

        for i in 0..<n {
            let a = ring[i]
            let b = ring[(i + 1) % n]
            let pa = screenPoint(a)
            let pb = screenPoint(b)
            if !pa.visible && !pb.visible { continue }
            if abs(pa.x - pb.x) > Float(Self.width) { continue }
            let col = (a.isVolcanoPeak || b.isVolcanoPeak) ? redBright : greenMid
            buffer.line(Int(pa.x), Int(pa.y), Int(pb.x), Int(pb.y), col)
            // Occasional ridge crease down to horizon for authentic Battlezone skyline.
            if i % 3 == 0 && pa.visible {
                buffer.line(Int(pa.x), Int(pa.y), Int(pa.x + (a.isVolcanoPeak ? 8 : 14)), horizonY, greenDim)
            }
        }
    }

    private func drawObstacle(_ obs: Obstacle, player: PlayerTank, horizonY: Int, shakeX: Float) {
        let r = obs.radius
        let h = obs.height
        let c = cosf(obs.yaw)
        let s = sinf(obs.yaw)
        func rot(_ lx: Float, _ ly: Float, _ lz: Float) -> (Float, Float, Float) {
            (obs.x + lx * c + lz * s, ly, obs.z - lx * s + lz * c)
        }
        let dist = hypotf(obs.x - player.x, obs.z - player.z)
        let col = dist < 95 ? greenBright : greenMid

        switch obs.kind {
        case .pyramid:
            let b0 = rot(-r, 0, -r)
            let b1 = rot( r, 0, -r)
            let b2 = rot( r, 0,  r)
            let b3 = rot(-r, 0,  r)
            let apex = (obs.x, h, obs.z)
            for (u, v) in [(b0, b1), (b1, b2), (b2, b3), (b3, b0), (b0, apex), (b1, apex), (b2, apex), (b3, apex)] {
                drawLine3D(u, v, player: player, horizonY: horizonY, shakeX: shakeX, color: col)
            }
        case .cube, .monolith:
            let w = obs.kind == .monolith ? r * 0.78 : r * 0.92
            let d = obs.kind == .monolith ? r * 0.55 : r * 0.92
            let b0 = rot(-w, 0, -d), b1 = rot(w, 0, -d), b2 = rot(w, 0, d), b3 = rot(-w, 0, d)
            let t0 = rot(-w, h, -d), t1 = rot(w, h, -d), t2 = rot(w, h, d), t3 = rot(-w, h, d)
            let edges = [(b0,b1),(b1,b2),(b2,b3),(b3,b0),(t0,t1),(t1,t2),(t2,t3),(t3,t0),(b0,t0),(b1,t1),(b2,t2),(b3,t3)]
            for (u, v) in edges {
                drawLine3D(u, v, player: player, horizonY: horizonY, shakeX: shakeX, color: col)
            }
        }
    }

    private func drawEnemyTank(_ e: EnemyTank, player: PlayerTank, horizonY: Int, shakeX: Float) {
        let ch = cosf(e.heading)
        let sh = sinf(e.heading)
        func toW(_ lx: Float, _ ly: Float, _ lz: Float) -> (Float, Float, Float) {
            (e.x + lx * ch + lz * sh, ly + e.y, e.z - lx * sh + lz * ch)
        }

        if e.kind == .saucer {
            // Classic spinning double-octagon flying saucer wireframe!
            let rOut: Float = 4.2
            let rIn: Float = 1.65
            let sides = 8
            for i in 0..<sides {
                let a0 = Float(i) * Float.pi * 2 / Float(sides) + e.treadPhase
                let a1 = Float(i + 1) * Float.pi * 2 / Float(sides) + e.treadPhase
                let c0 = cosf(a0), s0 = sinf(a0), c1 = cosf(a1), s1 = sinf(a1)
                let o0 = toW(c0 * rOut, 0, s0 * rOut), o1 = toW(c1 * rOut, 0, s1 * rOut)
                let t0 = toW(c0 * rIn, 1.35, s0 * rIn), t1 = toW(c1 * rIn, 1.35, s1 * rIn)
                let b0 = toW(c0 * rIn, -0.75, s0 * rIn), b1 = toW(c1 * rIn, -0.75, s1 * rIn)
                drawLine3D(o0, o1, player: player, horizonY: horizonY, shakeX: shakeX, color: amber)
                drawLine3D(t0, t1, player: player, horizonY: horizonY, shakeX: shakeX, color: redBright)
                drawLine3D(b0, b1, player: player, horizonY: horizonY, shakeX: shakeX, color: amber)
                drawLine3D(o0, t0, player: player, horizonY: horizonY, shakeX: shakeX, color: redBright)
                drawLine3D(o0, b0, player: player, horizonY: horizonY, shakeX: shakeX, color: amber)
            }
            return
        }

        if e.kind == .missile {
            let col = (fmodf(e.treadPhase, 1.0) < 0.5) ? redBright : amber
            let nose = toW(0, 0, 3.8)
            let b0 = toW(-0.9, -0.7, -2.0), b1 = toW(0.9, -0.7, -2.0)
            let b2 = toW(0.9, 0.7, -2.0), b3 = toW(-0.9, 0.7, -2.0)
            for (a, b) in [(b0,b1),(b1,b2),(b2,b3),(b3,b0),(b0,nose),(b1,nose),(b2,nose),(b3,nose)] {
                drawLine3D(a, b, player: player, horizonY: horizonY, shakeX: shakeX, color: col)
            }
            // Delta fins
            drawLine3D(toW(-0.9, 0, -2.0), toW(-2.3, -0.4, -2.6), player: player, horizonY: horizonY, shakeX: shakeX, color: redBright)
            drawLine3D(toW(-2.3, -0.4, -2.6), toW(-0.9, 0, 0.2), player: player, horizonY: horizonY, shakeX: shakeX, color: redBright)
            drawLine3D(toW(0.9, 0, -2.0), toW(2.3, -0.4, -2.6), player: player, horizonY: horizonY, shakeX: shakeX, color: redBright)
            drawLine3D(toW(2.3, -0.4, -2.6), toW(0.9, 0, 0.2), player: player, horizonY: horizonY, shakeX: shakeX, color: redBright)
            return
        }

        let telegraphBlink = e.telegraphTimer > 0 && fmodf(e.telegraphTimer * 18.0, 1.0) < 0.5
        let col = telegraphBlink ? whiteFlash : (e.kind == .supertank ? redBright : greenBright)

        // Lower hull / treads box
        let hw: Float = e.kind == .supertank ? 2.5 : 2.1
        let hl: Float = e.kind == .supertank ? 3.5 : 3.0
        let h0 = toW(-hw, 0.2, -hl), h1 = toW(hw, 0.2, -hl), h2 = toW(hw, 0.2, hl), h3 = toW(-hw, 0.2, hl)
        let u0 = toW(-hw * 0.9, 1.35, -hl * 0.85), u1 = toW(hw * 0.9, 1.35, -hl * 0.85)
        let u2 = toW(hw * 0.9, 1.35, hl * 0.85), u3 = toW(-hw * 0.9, 1.35, hl * 0.85)
        for (a, b) in [(h0,h1),(h1,h2),(h2,h3),(h3,h0),(u0,u1),(u1,u2),(u2,u3),(u3,u0),(h0,u0),(h1,u1),(h2,u2),(h3,u3)] {
            drawLine3D(a, b, player: player, horizonY: horizonY, shakeX: shakeX, color: col)
        }
        // Animated tread cleats
        let cleatShift = fmodf(e.treadPhase, 1.0) * 1.4
        for side: Float in [-hw, hw] {
            for zStep in -2...2 {
                let cz = Float(zStep) * 1.2 + cleatShift - 0.6
                drawLine3D(toW(side, 0.25, cz), toW(side, 0.8, cz), player: player, horizonY: horizonY, shakeX: shakeX, color: col)
            }
        }

        // Turret
        let tw: Float = e.kind == .supertank ? 1.55 : 1.25
        let tl: Float = 1.6
        let tb0 = toW(-tw, 1.35, -tl), tb1 = toW(tw, 1.35, -tl), tb2 = toW(tw, 1.35, tl), tb3 = toW(-tw, 1.35, tl)
        let tt0 = toW(-tw * 0.72, 2.35, -tl * 0.72), tt1 = toW(tw * 0.72, 2.35, -tl * 0.72)
        let tt2 = toW(tw * 0.72, 2.35, tl * 0.72), tt3 = toW(-tw * 0.72, 2.35, tl * 0.72)
        for (a, b) in [(tb0,tb1),(tb1,tb2),(tb2,tb3),(tb3,tb0),(tt0,tt1),(tt1,tt2),(tt2,tt3),(tt3,tt0),(tb0,tt0),(tb1,tt1),(tb2,tt2),(tb3,tt3)] {
            drawLine3D(a, b, player: player, horizonY: horizonY, shakeX: shakeX, color: col)
        }

        // Gun barrel (+ recoil + telegraph star)
        let recoilOff = e.recoil * 0.8
        let br0 = toW(0, 1.85, 1.2 - recoilOff)
        let br1 = toW(0, 1.85, 4.7 - recoilOff)
        drawLine3D(br0, br1, player: player, horizonY: horizonY, shakeX: shakeX, color: col)
        if e.telegraphTimer > 0 {
            drawLine3D(toW(-0.7, 1.85, 4.7), toW(0.7, 1.85, 4.7), player: player, horizonY: horizonY, shakeX: shakeX, color: redBright)
            drawLine3D(toW(0, 1.15, 4.7), toW(0, 2.55, 4.7), player: player, horizonY: horizonY, shakeX: shakeX, color: redBright)
        }

        // Small rotating antenna on turret rear.
        let ant0 = toW(-0.6, 2.35, -0.7)
        let ant1 = toW(-0.6 + sinf(e.treadPhase * 2) * 0.15, 3.6, -0.7)
        drawLine3D(ant0, ant1, player: player, horizonY: horizonY, shakeX: shakeX, color: col)
    }

    private func drawShell(_ s: Shell, player: PlayerTank, horizonY: Int, shakeX: Float) {
        let len: Float = 0.045
        let col = s.fromPlayer ? whiteFlash : redBright
        drawLine3D((s.x, s.y, s.z), (s.x - s.vx * len, s.y - s.vy * len, s.z - s.vz * len),
                   player: player, horizonY: horizonY, shakeX: shakeX, color: col)
        if let p = project(wx: s.x, wy: s.y, wz: s.z, player: player, horizonY: horizonY, shakeX: shakeX) {
            let r = max(2, min(7, Int(42.0 / p.z)))
            buffer.circleOutline(cx: Int(p.x), cy: Int(p.y), r: r, color: col)
        }
    }

    private func drawExplosion(_ ex: ExplosionEvent, player: PlayerTank, horizonY: Int, shakeX: Float) {
        let t = ex.age / max(ex.duration, 0.01)
        let spread = (1.5 + t * 14.0) * ex.scale
        let col = t < 0.35 ? whiteFlash : (t < 0.7 ? amber : redDim)
        let shards = 10
        for i in 0..<shards {
            let a = Float(i) * Float.pi * 2 / Float(shards) + Float(ex.id) * 0.7
            let elev = 0.35 + fmodf(Float(i) * 0.43, 0.9)
            let dx = cosf(a) * spread
            let dy = elev * spread * (1.0 - t * 0.4)
            let dz = sinf(a) * spread
            drawLine3D((ex.x + dx * 0.55, ex.y + dy * 0.55, ex.z + dz * 0.55),
                       (ex.x + dx, ex.y + dy, ex.z + dz),
                       player: player, horizonY: horizonY, shakeX: shakeX, color: col)
        }
    }

    private func drawReticle(cx: Int, cy: Int, locked: Bool) {
        let col = locked ? redBright : greenBright
        let outer = 34
        let inner = 12
        // Top/bottom vertical ticks + outer brackets matching Battlezone's iconic periscope sight.
        buffer.line(cx, cy - outer, cx, cy - inner, col)
        buffer.line(cx, cy + inner, cx, cy + outer, col)
        buffer.line(cx - outer, cy, cx - inner, cy, col)
        buffer.line(cx + inner, cy, cx + outer, cy, col)
        if locked {
            buffer.line(cx - 18, cy - 18, cx - 10, cy - 18, redBright)
            buffer.line(cx - 18, cy - 18, cx - 18, cy - 10, redBright)
            buffer.line(cx + 18, cy - 18, cx + 10, cy - 18, redBright)
            buffer.line(cx + 18, cy - 18, cx + 18, cy - 10, redBright)
            buffer.line(cx - 18, cy + 18, cx - 10, cy + 18, redBright)
            buffer.line(cx - 18, cy + 18, cx - 18, cy + 10, redBright)
            buffer.line(cx + 18, cy + 18, cx + 10, cy + 18, redBright)
            buffer.line(cx + 18, cy + 18, cx + 18, cy + 10, redBright)
        }
    }

    private func drawRadar(sim: Simulation) {
        // Elite-inspired tilted oval radar plate with extruded underside rim thickness.
        let cx = Self.width / 2
        let cy = 42
        let rx: Float = 76
        let ry: Float = 26
        let thickness = 6

        func ellipse(cyOff: Int, scale: Float, color: UInt32, lowerOnly: Bool = false) {
            let steps = 40
            let start = lowerOnly ? 0 : 0
            let end = lowerOnly ? steps / 2 : steps
            var px = cx + Int(cosf(Float(start) * Float.pi * 2 / Float(steps)) * rx * scale)
            var py = cy + cyOff + Int(sinf(Float(start) * Float.pi * 2 / Float(steps)) * ry * scale)
            for i in (start + 1)...end {
                let a = Float(i) * Float.pi * 2 / Float(steps)
                let nx = cx + Int(cosf(a) * rx * scale)
                let ny = cy + cyOff + Int(sinf(a) * ry * scale)
                buffer.line(px, py, nx, ny, color)
                px = nx; py = ny
            }
        }

        // Solid underside rim & vertical side bevel edges
        ellipse(cyOff: thickness, scale: 1.0, color: redDim, lowerOnly: true)
        buffer.line(cx - Int(rx), cy, cx - Int(rx), cy + thickness, redDim)
        buffer.line(cx + Int(rx), cy, cx + Int(rx), cy + thickness, redDim)
        buffer.line(cx - Int(rx * 0.65), cy + Int(ry * 0.76), cx - Int(rx * 0.65), cy + Int(ry * 0.76) + thickness, redDim)
        buffer.line(cx + Int(rx * 0.65), cy + Int(ry * 0.76), cx + Int(rx * 0.65), cy + Int(ry * 0.76) + thickness, redDim)

        ellipse(cyOff: 0, scale: 1.0, color: redBright)
        ellipse(cyOff: 0, scale: 0.65, color: redDim)
        ellipse(cyOff: 0, scale: 0.33, color: redDim)
        // Cardinal axes
        buffer.line(cx - Int(rx), cy, cx + Int(rx), cy, redDim)
        buffer.line(cx, cy - Int(ry), cx, cy + Int(ry), redDim)

        // Subtle ground cover markers on the scanner plane.
        for obs in sim.world.obstacles {
            let dx = obs.x - sim.player.x
            let dz = obs.z - sim.player.z
            let oxN = (dx * sim.player.rightX + dz * sim.player.rightZ) / Simulation.radarRange
            let ozN = (dx * sim.player.forwardX + dz * sim.player.forwardZ) / Simulation.radarRange
            guard hypotf(oxN, ozN) < 0.88 else { continue }
            let ox = cx + Int(oxN * (rx - 5))
            let oy = cy - Int(ozN * (ry - 3))
            buffer.fillRect(ox - 1, oy - 1, 3, 2, greenDim)
        }

        // Forward FOV wedge
        buffer.line(cx, cy, cx - Int(rx * 0.52), cy - Int(ry * 0.85), redDim)
        buffer.line(cx, cy, cx + Int(rx * 0.52), cy - Int(ry * 0.85), redDim)
        // Sweep line
        let sx = cx + Int(sinf(sim.radarAngle) * (rx - 2))
        let sy = cy - Int(cosf(sim.radarAngle) * (ry - 1))
        buffer.line(cx, cy, sx, sy, redBright)
        // Center player blip
        buffer.fillRect(cx - 1, cy - 1, 3, 3, whiteFlash)

        // Flat blips directly on the scanner plane (no stalks).
        for e in sim.enemies where e.alive {
            let dx = e.x - sim.player.x
            let dz = e.z - sim.player.z
            let bxN = (dx * sim.player.rightX + dz * sim.player.rightZ) / Simulation.radarRange
            let bzN = (dx * sim.player.forwardX + dz * sim.player.forwardZ) / Simulation.radarRange
            let d = hypotf(bxN, bzN)
            let scale: Float = d > 0.90 ? 0.90 / d : 1.0
            let bx = cx + Int(bxN * scale * (rx - 6))
            let by = cy - Int(bzN * scale * (ry - 4))
            let bCol = (e.kind == .supertank || e.kind == .missile) ? amber : (e.kind == .saucer ? whiteFlash : redBright)
            if e.kind == .saucer {
                buffer.fillRect(bx - 3, by - 1, 7, 3, bCol)
            } else {
                buffer.fillRect(bx - 2, by - 2, 5, 4, bCol)
            }
        }
    }

    private func drawHUD(sim: Simulation) {
        let scoreStr = String(format: "%06d", sim.score)
        let highStr = String(format: "%06d", sim.highScore)
        BBCFont.draw("SCORE", x: 20, y: 16, scale: 1, color: greenBright, into: &buffer)
        BBCFont.draw(scoreStr, x: 20, y: 28, scale: 2, color: greenBright, into: &buffer)

        let hw = BBCFont.width(of: "HIGH", scale: 1)
        BBCFont.draw("HIGH", x: Self.width - 20 - hw, y: 16, scale: 1, color: redBright, into: &buffer)
        let hvw = BBCFont.width(of: highStr, scale: 2)
        BBCFont.draw(highStr, x: Self.width - 20 - hvw, y: 28, scale: 2, color: redBright, into: &buffer)

        // Crisp wireframe tank icons bottom left (treads, roadwheels, sloped hull, turret, barrel, antenna).
        for i in 0..<max(0, sim.lives) {
            let lx = 18 + i * 38
            let ly = Self.height - 16
            // Track belt + wheels
            buffer.line(lx + 1, ly, lx + 25, ly, greenBright)
            buffer.line(lx, ly - 2, lx + 1, ly, greenBright)
            buffer.line(lx + 26, ly - 2, lx + 25, ly, greenBright)
            buffer.line(lx, ly - 4, lx + 26, ly - 4, greenBright)
            for w in 0..<4 { buffer.setPixel(lx + 4 + w * 6, ly - 2, greenMid) }
            // Sloped hull
            buffer.line(lx + 2, ly - 4, lx + 5, ly - 7, greenBright)
            buffer.line(lx + 24, ly - 4, lx + 21, ly - 7, greenBright)
            buffer.line(lx + 5, ly - 7, lx + 21, ly - 7, greenBright)
            // Turret + barrel + antenna
            buffer.line(lx + 8, ly - 7, lx + 10, ly - 11, greenBright)
            buffer.line(lx + 18, ly - 7, lx + 16, ly - 11, greenBright)
            buffer.line(lx + 10, ly - 11, lx + 16, ly - 11, greenBright)
            buffer.line(lx + 17, ly - 9, lx + 29, ly - 9, greenBright)
            buffer.line(lx + 9, ly - 11, lx + 8, ly - 16, greenMid)
        }

        if isEnemyCentered(sim: sim) {
            let msg = "LOCK"
            let mw = BBCFont.width(of: msg, scale: 1)
            BBCFont.draw(msg, x: Self.width / 2 - mw / 2, y: 88, scale: 1, color: redBright, into: &buffer)
        }

        if sim.statusMessageTimer > 0 && !sim.statusMessage.isEmpty && sim.mode == .playing {
            let sw = BBCFont.width(of: sim.statusMessage, scale: 1)
            BBCFont.draw(sim.statusMessage, x: Self.width / 2 - sw / 2, y: 102, scale: 1, color: amber, into: &buffer)
        }

        if let threat = sim.incomingThreatBearing, sim.mode == .playing {
            let warn = threat < -0.25 ? "<<< INCOMING" : (threat > 0.25 ? "INCOMING >>>" : "!! INCOMING !!")
            let ww = BBCFont.width(of: warn, scale: 1)
            if fmodf(sim.time * 8.0, 1.0) < 0.65 {
                BBCFont.draw(warn, x: Self.width / 2 - ww / 2, y: 118, scale: 1, color: redBright, into: &buffer)
            }
        }

        if sim.mode == .paused {
            let msg = "PAUSED"
            let mw = BBCFont.width(of: msg, scale: 3)
            buffer.fillRect(Self.width / 2 - mw / 2 - 12, Self.height / 2 - 22, mw + 24, 42, bg)
            BBCFont.draw(msg, x: Self.width / 2 - mw / 2, y: Self.height / 2 - 12, scale: 3, color: redBright, into: &buffer)
        } else if sim.mode == .enteringInitials {
            let head = "NEW HIGH SCORE!"
            let hw = BBCFont.width(of: head, scale: 2)
            let boxW = 300
            buffer.fillRect(Self.width / 2 - boxW / 2, Self.height / 2 - 46, boxW, 96, bg)
            BBCFont.draw(head, x: Self.width / 2 - hw / 2, y: Self.height / 2 - 34, scale: 2, color: amber, into: &buffer)
            let disp = sim.pendingInitials.padding(toLength: 4, withPad: "-", startingAt: 0)
            let dw = BBCFont.width(of: disp, scale: 3)
            BBCFont.draw(disp, x: Self.width / 2 - dw / 2, y: Self.height / 2 - 4, scale: 3, color: greenBright, into: &buffer)
            let sub = "TYPE INITIALS - RETURN"
            let sw = BBCFont.width(of: sub, scale: 1)
            BBCFont.draw(sub, x: Self.width / 2 - sw / 2, y: Self.height / 2 + 30, scale: 1, color: whiteFlash, into: &buffer)
        } else if sim.mode == .gameOver {
            let msg = "GAME OVER"
            let mw = BBCFont.width(of: msg, scale: 3)
            buffer.fillRect(Self.width / 2 - mw / 2 - 14, Self.height / 2 - 36, mw + 28, 72, bg)
            BBCFont.draw(msg, x: Self.width / 2 - mw / 2, y: Self.height / 2 - 22, scale: 3, color: redBright, into: &buffer)
            let sub = "SPACE OR F1 TO PLAY AGAIN"
            let sw = BBCFont.width(of: sub, scale: 1)
            BBCFont.draw(sub, x: Self.width / 2 - sw / 2, y: Self.height / 2 + 16, scale: 1, color: greenBright, into: &buffer)
        }
    }

    private func drawCracks(level: Int) {
        if level >= 1 {
            buffer.line(0, 0, 74, 62, redDim)
            buffer.line(74, 62, 118, 48, redDim)
            buffer.line(74, 62, 64, 112, redDim)
        }
        if level >= 2 {
            buffer.line(Self.width - 1, 20, Self.width - 96, 84, redDim)
            buffer.line(Self.width - 96, 84, Self.width - 134, 70, redDim)
            buffer.line(Self.width - 96, 84, Self.width - 80, 148, redDim)
        }
    }

    private func isEnemyCentered(sim: Simulation) -> Bool {
        for e in sim.enemies where e.alive {
            let dx = e.x - sim.player.x
            let dz = e.z - sim.player.z
            let d = hypotf(dx, dz)
            guard d < 140 else { continue }
            let ang = abs(WorldMap.wrapAngle(atan2f(dx, dz) - sim.player.heading))
            if ang < 0.045 && !sim.world.isBlocked(ax: sim.player.x, az: sim.player.z, bx: e.x, bz: e.z) {
                return true
            }
        }
        return false
    }
}
