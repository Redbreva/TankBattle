import Foundation
import simd

public enum GameMode: Equatable, Sendable {
    case title
    case playing
    case paused
    case gameOver
    case enteringInitials
    case highScores
    case controls
    case briefing
}

public enum DriveMode: String, Equatable, Sendable {
    case modern = "MODERN"
    case classic = "CLASSIC"

    public var toggled: DriveMode { self == .modern ? .classic : .modern }
}

public enum ObstacleKind: String, Equatable, Sendable {
    case pyramid
    case cube
    case monolith
}

public struct Obstacle: Equatable, Sendable {
    public var x: Float
    public var z: Float
    public var radius: Float
    public var height: Float
    public var yaw: Float
    public var kind: ObstacleKind

    public init(x: Float, z: Float, radius: Float, height: Float, yaw: Float = 0, kind: ObstacleKind) {
        self.x = x
        self.z = z
        self.radius = radius
        self.height = height
        self.yaw = yaw
        self.kind = kind
    }
}

public enum EnemyKind: Equatable, Sendable {
    case tank
    case supertank
    case missile
    case saucer
}

public struct EnemyTank: Equatable, Sendable {
    public var id: Int
    public var kind: EnemyKind
    public var x: Float
    public var y: Float = 0
    public var z: Float
    public var heading: Float      // radians, 0 = +Z, +yaw turns right (clockwise looking down)
    public var turretYaw: Float    // world-space turret angle
    public var speed: Float
    public var treadPhase: Float
    public var recoil: Float
    public var fireCooldown: Float
    public var telegraphTimer: Float = 0   // >0 while winding up a shot (visible & audible warning!)
    public var aiTimer: Float
    public var aiState: AIState
    public var targetX: Float
    public var targetZ: Float
    public var alive: Bool
    public var radius: Float = 2.6

    public enum AIState: Equatable, Sendable {
        case patrol
        case approach
        case aimAndFire
        case flank
    }

    public init(id: Int, kind: EnemyKind = .tank, x: Float, z: Float, heading: Float) {
        self.id = id
        self.kind = kind
        self.x = x
        self.z = z
        self.heading = heading
        self.turretYaw = heading
        self.speed = 0
        self.treadPhase = 0
        self.recoil = 0
        self.fireCooldown = 3.4
        self.telegraphTimer = 0
        self.aiTimer = 1.8
        self.aiState = .approach
        self.targetX = 0
        self.targetZ = 0
        self.alive = true
        switch kind {
        case .tank:      self.radius = 2.6
        case .supertank: self.radius = 2.9
        case .missile:   self.radius = 2.0
        case .saucer:    self.radius = 3.6; self.y = 4.6
        }
    }
}

public struct Shell: Equatable, Sendable {
    public var x: Float
    public var y: Float
    public var z: Float
    public var vx: Float
    public var vy: Float
    public var vz: Float
    public var fromPlayer: Bool
    public var life: Float
    public var maxLife: Float

    public init(x: Float, y: Float, z: Float, vx: Float, vy: Float, vz: Float, fromPlayer: Bool, life: Float = 3.2) {
        self.x = x
        self.y = y
        self.z = z
        self.vx = vx
        self.vy = vy
        self.vz = vz
        self.fromPlayer = fromPlayer
        self.life = life
        self.maxLife = life
    }
}

public struct ExplosionEvent: Equatable, Sendable {
    public var id: Int
    public var x: Float
    public var y: Float
    public var z: Float
    public var age: Float
    public var duration: Float
    public var scale: Float

    public init(id: Int, x: Float, y: Float, z: Float, duration: Float = 1.15, scale: Float = 1.0) {
        self.id = id
        self.x = x
        self.y = y
        self.z = z
        self.age = 0
        self.duration = duration
        self.scale = scale
    }
}

public struct DustPuff: Equatable, Sendable {
    public var x: Float
    public var y: Float
    public var z: Float
    public var vx: Float
    public var vy: Float
    public var vz: Float
    public var age: Float
    public var duration: Float
    public var size: Float
    public var isFire: Bool

    public init(x: Float, y: Float, z: Float, vx: Float, vy: Float, vz: Float, duration: Float, size: Float, isFire: Bool) {
        self.x = x
        self.y = y
        self.z = z
        self.vx = vx
        self.vy = vy
        self.vz = vz
        self.age = 0
        self.duration = duration
        self.size = size
        self.isFire = isFire
    }
}

public struct DebrisChunk: Equatable, Sendable {
    public var x: Float
    public var y: Float
    public var z: Float
    public var vx: Float
    public var vy: Float
    public var vz: Float
    public var rotX: Float
    public var rotY: Float
    public var spinX: Float
    public var spinY: Float
    public var age: Float
    public var duration: Float
    public var size: Float
    public var isHot: Bool

    public init(
        x: Float, y: Float, z: Float,
        vx: Float, vy: Float, vz: Float,
        rotX: Float, rotY: Float, spinX: Float, spinY: Float,
        duration: Float, size: Float, isHot: Bool
    ) {
        self.x = x; self.y = y; self.z = z
        self.vx = vx; self.vy = vy; self.vz = vz
        self.rotX = rotX; self.rotY = rotY
        self.spinX = spinX; self.spinY = spinY
        self.age = 0; self.duration = duration
        self.size = size; self.isHot = isHot
    }
}

public struct PlayerInput: Equatable, Sendable {
    public var leftTread: Float = 0     // -1...1 (classic)
    public var rightTread: Float = 0    // -1...1 (classic)
    public var throttle: Float = 0      // -1...1 (modern)
    public var steer: Float = 0         // -1 left ... +1 right (modern)
    public var firePressed: Bool = false

    public init() {}
}

public enum SoundEvent: Equatable, Sendable {
    case playerCannon
    case enemyCannon(pan: Float, distance: Float)
    case enemyTelegraph(pan: Float, distance: Float)
    case explosion(pan: Float, distance: Float, big: Bool)
    case ricochet(pan: Float, distance: Float)
    case radarPing(alert: Bool)
    case playerHit
    case enemyAlert
    case missileAlert
    case saucerSpawn
    case extraLife
    case gameOver
    case startGame
}

public struct PlayerTank: Equatable, Sendable {
    public var x: Float = 0
    public var z: Float = 0
    public var heading: Float = 0     // radians, 0 = +Z, + turns right
    public var speed: Float = 0       // m/s
    public var turnRate: Float = 0    // rad/s
    public var leftTrackSpeed: Float = 0
    public var rightTrackSpeed: Float = 0
    public var treadPhase: Float = 0
    public var recoil: Float = 0      // 0...1
    public var muzzleFlash: Float = 0 // 0...1
    public var pitchRock: Float = 0   // chassis pitch from accel/recoil
    public var screenShake: Float = 0
    public var hitFlash: Float = 0
    public var crackLevel: Int = 0    // 0...3
    public var reloadCooldown: Float = 0
    public var invulnerableTimer: Float = 0
    public var radius: Float = 2.6

    public var forwardX: Float { sinf(heading) }
    public var forwardZ: Float { cosf(heading) }
    public var rightX: Float { cosf(heading) }
    public var rightZ: Float { -sinf(heading) }

    public init() {}
}

public struct HighScoreEntry: Codable, Equatable, Sendable {
    public var name: String
    public var score: Int
    public var kills: Int

    public init(name: String, score: Int, kills: Int = 0) {
        self.name = name
        self.score = score
        self.kills = kills
    }
}
