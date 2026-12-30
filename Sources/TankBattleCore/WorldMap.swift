import Foundation

public struct MountainVertex: Equatable, Sendable {
    public var angle: Float     // radians around origin
    public var height: Float    // 0...1 normalized ridge height
    public var isVolcanoPeak: Bool
}

public struct WorldMap: Equatable, Sendable {
    public static let arenaHalfSize: Float = 185
    public static let horizonRadius: Float = 360

    public var obstacles: [Obstacle]
    public var horizon: [MountainVertex]

    public init() {
        // Balanced tactical layout: clear sightlines from spawn (0,0) with cover flanks.
        self.obstacles = [
            Obstacle(x: -26, z: 38,  radius: 6.5, height: 10.5, yaw: 0.25, kind: .pyramid),
            Obstacle(x:  34, z: 48,  radius: 6.0, height: 7.2,  yaw: -0.35, kind: .cube),
            Obstacle(x: -58, z: -12, radius: 7.0, height: 8.5,  yaw: 0.6, kind: .cube),
            Obstacle(x:  62, z: -24, radius: 7.5, height: 12.0, yaw: 0.1, kind: .pyramid),
            Obstacle(x:   4, z: 96,  radius: 8.5, height: 13.5, yaw: 0.45, kind: .monolith),
            Obstacle(x: -74, z: 76,  radius: 7.0, height: 11.0, yaw: -0.2, kind: .pyramid),
            Obstacle(x:  82, z: 86,  radius: 6.5, height: 8.0,  yaw: 0.78, kind: .cube),
            Obstacle(x: -18, z: -64, radius: 7.5, height: 11.5, yaw: -0.5, kind: .monolith),
            Obstacle(x:  28, z: -88, radius: 7.0, height: 10.0, yaw: 0.2, kind: .pyramid),
            Obstacle(x: -96, z: -78, radius: 8.0, height: 9.0,  yaw: 0.35, kind: .cube),
        ]

        // Deterministic jagged horizon mountain ring with one prominent erupting volcano at ~0.35 rad.
        var ring: [MountainVertex] = []
        let count = 64
        for i in 0..<count {
            let t = Float(i) / Float(count)
            let a = t * Float.pi * 2
            let wave1 = sinf(a * 5.0 + 0.4) * 0.16
            let wave2 = sinf(a * 13.0 + 1.9) * 0.09
            let wave3 = sinf(a * 23.0 + 0.7) * 0.05
            var h = max(0.10, 0.28 + wave1 + wave2 + wave3)

            // Prominent volcano cone around angle 0.32 rad (visible right ahead-right on start).
            let da = abs(Self.wrapAngle(a - 0.32))
            var volcano = false
            if da < 0.34 {
                let cone = max(0, 1 - da / 0.34)
                let peak = cone * 0.72
                // Slight flattened crater rim at the top.
                let rim = da < 0.045 ? (0.045 - da) * 2.1 : 0
                h = max(h, 0.25 + peak - rim)
                volcano = da < 0.09
            }
            ring.append(MountainVertex(angle: a, height: min(1.0, h), isVolcanoPeak: volcano))
        }
        self.horizon = ring
    }

    public static func wrapAngle(_ a: Float) -> Float {
        var r = fmodf(a + Float.pi, Float.pi * 2)
        if r < 0 { r += Float.pi * 2 }
        return r - Float.pi
    }

    /// Returns true if the line segment (ax,az)-(bx,bz) intersects any obstacle circle.
    public func isBlocked(ax: Float, az: Float, bx: Float, bz: Float, padding: Float = 0.0) -> Bool {
        let dx = bx - ax
        let dz = bz - az
        let len2 = dx * dx + dz * dz
        guard len2 > 0.0001 else { return false }
        for obs in obstacles {
            let r = obs.radius + padding
            let t = max(0, min(1, ((obs.x - ax) * dx + (obs.z - az) * dz) / len2))
            let px = ax + dx * t
            let pz = az + dz * t
            let ex = obs.x - px
            let ez = obs.z - pz
            if ex * ex + ez * ez < r * r {
                return true
            }
        }
        return false
    }

    /// Resolves circle-vs-obstacle and arena-boundary collisions smoothly so tanks slide.
    public func resolveCircle(x: inout Float, z: inout Float, radius: Float) -> Bool {
        var hit = false
        for obs in obstacles {
            let minDist = obs.radius + radius
            let dx = x - obs.x
            let dz = z - obs.z
            let d2 = dx * dx + dz * dz
            if d2 < minDist * minDist {
                let d = sqrtf(max(d2, 0.0001))
                let nx = dx / d
                let nz = dz / d
                x = obs.x + nx * minDist
                z = obs.z + nz * minDist
                hit = true
            }
        }
        let limit = Self.arenaHalfSize - radius
        if x > limit { x = limit; hit = true }
        if x < -limit { x = -limit; hit = true }
        if z > limit { z = limit; hit = true }
        if z < -limit { z = -limit; hit = true }
        return hit
    }

    public func obstacleHit(x: Float, y: Float, z: Float) -> Bool {
        for obs in obstacles {
            if y > obs.height { continue }
            // Taper radius for pyramids so shells can skim past their peak.
            let frac = obs.kind == .pyramid ? max(0.08, 1.0 - y / max(obs.height, 0.1)) : 1.0
            let r = obs.radius * frac
            let dx = x - obs.x
            let dz = z - obs.z
            if dx * dx + dz * dz < r * r {
                return true
            }
        }
        return false
    }
}
