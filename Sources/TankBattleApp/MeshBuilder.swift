import Foundation
import simd
import TankBattleCore

struct MeshVertex {
    var position: SIMD3<Float>
    var normal: SIMD3<Float>
}

struct MeshRange {
    var firstVertex: Int
    var vertexCount: Int
}

/// Procedural beveled 3D geometry for the v0.1 evaluation slice (later replaceable by Blender `.mesh` in M3).
final class MeshBuilder {
    private(set) var vertices: [MeshVertex] = []

    let groundRange: MeshRange
    let pyramidRange: MeshRange
    let cubeRange: MeshRange
    let monolithRange: MeshRange
    let hullRange: MeshRange
    let turretRange: MeshRange
    let barrelRange: MeshRange
    let shellRange: MeshRange
    let missileRange: MeshRange
    let saucerRange: MeshRange
    let horizonRange: MeshRange

    init(world: WorldMap) {
        self.groundRange = Self.buildGround(into: &vertices)
        self.pyramidRange = Self.buildPyramid(into: &vertices)
        self.cubeRange = Self.buildBunkerCube(into: &vertices)
        self.monolithRange = Self.buildMonolith(into: &vertices)
        self.hullRange = Self.buildTankHull(into: &vertices)
        self.turretRange = Self.buildTankTurret(into: &vertices)
        self.barrelRange = Self.buildBarrel(into: &vertices)
        self.shellRange = Self.buildBox(center: .zero, half: SIMD3(0.28, 0.24, 0.95), into: &vertices)
        self.missileRange = Self.buildMissile(into: &vertices)
        self.saucerRange = Self.buildSaucer(into: &vertices)
        self.horizonRange = Self.buildHorizonRing(world.horizon, into: &vertices)
    }

    private static func addTri(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, into out: inout [MeshVertex]) {
        let n = simd_normalize(simd_cross(b - a, c - a))
        out.append(MeshVertex(position: a, normal: n))
        out.append(MeshVertex(position: b, normal: n))
        out.append(MeshVertex(position: c, normal: n))
    }

    private static func addQuad(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, _ d: SIMD3<Float>, into out: inout [MeshVertex]) {
        addTri(a, b, c, into: &out)
        addTri(a, c, d, into: &out)
    }

    private static func buildBox(center: SIMD3<Float>, half h: SIMD3<Float>, into out: inout [MeshVertex]) -> MeshRange {
        let start = out.count
        let p000 = center + SIMD3(-h.x, -h.y, -h.z)
        let p100 = center + SIMD3( h.x, -h.y, -h.z)
        let p110 = center + SIMD3( h.x,  h.y, -h.z)
        let p010 = center + SIMD3(-h.x,  h.y, -h.z)
        let p001 = center + SIMD3(-h.x, -h.y,  h.z)
        let p101 = center + SIMD3( h.x, -h.y,  h.z)
        let p111 = center + SIMD3( h.x,  h.y,  h.z)
        let p011 = center + SIMD3(-h.x,  h.y,  h.z)
        // Outward CCW faces
        addQuad(p001, p101, p111, p011, into: &out) // +Z
        addQuad(p100, p000, p010, p110, into: &out) // -Z
        addQuad(p101, p100, p110, p111, into: &out) // +X
        addQuad(p000, p001, p011, p010, into: &out) // -X
        addQuad(p011, p111, p110, p010, into: &out) // +Y
        addQuad(p000, p100, p101, p001, into: &out) // -Y
        return MeshRange(firstVertex: start, vertexCount: out.count - start)
    }

    private static func buildGround(into out: inout [MeshVertex]) -> MeshRange {
        let start = out.count
        let r: Float = 380
        addQuad(SIMD3(-r, 0, -r), SIMD3(-r, 0, r), SIMD3(r, 0, r), SIMD3(r, 0, -r), into: &out)
        return MeshRange(firstVertex: start, vertexCount: out.count - start)
    }

    /// Unit pyramid (radius 1, height 1) with stepped base plinth for strong ground contact.
    private static func buildPyramid(into out: inout [MeshVertex]) -> MeshRange {
        let start = out.count
        _ = buildBox(center: SIMD3(0, 0.04, 0), half: SIMD3(1.04, 0.04, 1.04), into: &out)
        let b0 = SIMD3<Float>(-0.98, 0.08, -0.98)
        let b1 = SIMD3<Float>( 0.98, 0.08, -0.98)
        let b2 = SIMD3<Float>( 0.98, 0.08,  0.98)
        let b3 = SIMD3<Float>(-0.98, 0.08,  0.98)
        let top = SIMD3<Float>(0, 1.0, 0)
        addTri(b0, top, b1, into: &out)
        addTri(b1, top, b2, into: &out)
        addTri(b2, top, b3, into: &out)
        addTri(b3, top, b0, into: &out)
        return MeshRange(firstVertex: start, vertexCount: out.count - start)
    }

    /// Reinforced concrete desert bunker block with chamfered cap & base plinth.
    private static func buildBunkerCube(into out: inout [MeshVertex]) -> MeshRange {
        let start = out.count
        _ = buildBox(center: SIMD3(0, 0.08, 0), half: SIMD3(0.96, 0.08, 0.96), into: &out)
        _ = buildBox(center: SIMD3(0, 0.50, 0), half: SIMD3(0.86, 0.40, 0.86), into: &out)
        _ = buildBox(center: SIMD3(0, 0.93, 0), half: SIMD3(0.92, 0.06, 0.92), into: &out)
        return MeshRange(firstVertex: start, vertexCount: out.count - start)
    }

    /// Tall faceted basalt monolith with tapered crown.
    private static func buildMonolith(into out: inout [MeshVertex]) -> MeshRange {
        let start = out.count
        _ = buildBox(center: SIMD3(0, 0.35, 0), half: SIMD3(0.76, 0.35, 0.54), into: &out)
        _ = buildBox(center: SIMD3(0, 0.78, 0), half: SIMD3(0.62, 0.14, 0.44), into: &out)
        _ = buildBox(center: SIMD3(0, 0.94, 0), half: SIMD3(0.48, 0.06, 0.34), into: &out)
        return MeshRange(firstVertex: start, vertexCount: out.count - start)
    }

    /// Detailed multi-part tank hull: tracks, armored side skirts, sloped glacis, rear engine deck.
    private static func buildTankHull(into out: inout [MeshVertex]) -> MeshRange {
        let start = out.count
        // Left & right tread assemblies
        _ = buildBox(center: SIMD3(-1.62, 0.46, 0), half: SIMD3(0.48, 0.46, 2.85), into: &out)
        _ = buildBox(center: SIMD3( 1.62, 0.46, 0), half: SIMD3(0.48, 0.46, 2.85), into: &out)
        // Armored side skirts overhanging treads
        _ = buildBox(center: SIMD3(-1.75, 0.82, -0.05), half: SIMD3(0.42, 0.18, 2.65), into: &out)
        _ = buildBox(center: SIMD3( 1.75, 0.82, -0.05), half: SIMD3(0.42, 0.18, 2.65), into: &out)
        // Central lower tub & deck
        _ = buildBox(center: SIMD3(0, 0.78, -0.05), half: SIMD3(1.25, 0.46, 2.55), into: &out)
        // Raised rear engine deck
        _ = buildBox(center: SIMD3(0, 1.32, -1.65), half: SIMD3(1.18, 0.18, 0.95), into: &out)
        // Sloped front glacis wedge
        let fl = SIMD3<Float>(-1.25, 0.55, 2.55), fr = SIMD3<Float>(1.25, 0.55, 2.55)
        let tl = SIMD3<Float>(-1.25, 1.24, 1.45), tr = SIMD3<Float>(1.25, 1.24, 1.45)
        let fbl = SIMD3<Float>(-1.25, 0.55, 1.45), fbr = SIMD3<Float>(1.25, 0.55, 1.45)
        addQuad(fl, fr, tr, tl, into: &out)
        addTri(fl, tl, fbl, into: &out)
        addTri(fr, fbr, tr, into: &out)
        return MeshRange(firstVertex: start, vertexCount: out.count - start)
    }

    /// Beveled modern MBT turret with bustle & commander hatch.
    private static func buildTankTurret(into out: inout [MeshVertex]) -> MeshRange {
        let start = out.count
        _ = buildBox(center: SIMD3(0, 1.68, -0.25), half: SIMD3(1.26, 0.36, 1.55), into: &out)
        _ = buildBox(center: SIMD3(0, 1.98, -0.45), half: SIMD3(0.95, 0.14, 1.15), into: &out)
        // Front cheek wedges
        _ = buildBox(center: SIMD3(-0.78, 1.66, 1.25), half: SIMD3(0.45, 0.28, 0.35), into: &out)
        _ = buildBox(center: SIMD3( 0.78, 1.66, 1.25), half: SIMD3(0.45, 0.28, 0.35), into: &out)
        // Commander cupola
        _ = buildBox(center: SIMD3(-0.42, 2.20, -0.55), half: SIMD3(0.32, 0.14, 0.32), into: &out)
        // Antenna mast
        _ = buildBox(center: SIMD3(-0.92, 2.85, -1.25), half: SIMD3(0.03, 0.85, 0.03), into: &out)
        return MeshRange(firstVertex: start, vertexCount: out.count - start)
    }

    /// Main gun barrel + fume extractor + muzzle brake along +Z.
    private static func buildBarrel(into out: inout [MeshVertex]) -> MeshRange {
        let start = out.count
        _ = buildBox(center: SIMD3(0, 0, 1.65), half: SIMD3(0.14, 0.14, 1.85), into: &out)
        _ = buildBox(center: SIMD3(0, 0, 1.85), half: SIMD3(0.22, 0.22, 0.42), into: &out) // bore evacuator
        _ = buildBox(center: SIMD3(0, 0, 3.52), half: SIMD3(0.24, 0.18, 0.24), into: &out) // muzzle brake
        return MeshRange(firstVertex: start, vertexCount: out.count - start)
    }

    private static func buildMissile(into out: inout [MeshVertex]) -> MeshRange {
        let start = out.count
        _ = buildBox(center: SIMD3(0, 0, -0.4), half: SIMD3(0.55, 0.45, 2.1), into: &out)
        // Tapered nose cone along +Z
        let nose = SIMD3<Float>(0, 0, 3.6)
        let n0 = SIMD3<Float>(-0.55, -0.45, 1.7), n1 = SIMD3<Float>(0.55, -0.45, 1.7)
        let n2 = SIMD3<Float>(0.55, 0.45, 1.7), n3 = SIMD3<Float>(-0.55, 0.45, 1.7)
        addTri(n0, n1, nose, into: &out)
        addTri(n1, n2, nose, into: &out)
        addTri(n2, n3, nose, into: &out)
        addTri(n3, n0, nose, into: &out)
        // Delta wings
        _ = buildBox(center: SIMD3(-1.35, -0.1, -1.6), half: SIMD3(0.95, 0.08, 1.15), into: &out)
        _ = buildBox(center: SIMD3( 1.35, -0.1, -1.6), half: SIMD3(0.95, 0.08, 1.15), into: &out)
        _ = buildBox(center: SIMD3(0, 0.95, -1.8), half: SIMD3(0.08, 0.65, 0.85), into: &out)
        return MeshRange(firstVertex: start, vertexCount: out.count - start)
    }

    private static func buildSaucer(into out: inout [MeshVertex]) -> MeshRange {
        let start = out.count
        let rOut: Float = 4.2
        let rIn: Float = 1.65
        let sides = 12
        for i in 0..<sides {
            let a0 = Float(i) * Float.pi * 2 / Float(sides)
            let a1 = Float(i + 1) * Float.pi * 2 / Float(sides)
            let c0 = cosf(a0), s0 = sinf(a0), c1 = cosf(a1), s1 = sinf(a1)
            let o0 = SIMD3<Float>(c0 * rOut, 0, s0 * rOut)
            let o1 = SIMD3<Float>(c1 * rOut, 0, s1 * rOut)
            let t0 = SIMD3<Float>(c0 * rIn, 1.35, s0 * rIn)
            let t1 = SIMD3<Float>(c1 * rIn, 1.35, s1 * rIn)
            let b0 = SIMD3<Float>(c0 * rIn, -0.85, s0 * rIn)
            let b1 = SIMD3<Float>(c1 * rIn, -0.85, s1 * rIn)
            addQuad(o0, o1, t1, t0, into: &out)
            addQuad(o1, o0, b0, b1, into: &out)
            addTri(SIMD3(0, 1.65, 0), t0, t1, into: &out)
            addTri(SIMD3(0, -1.05, 0), b1, b0, into: &out)
        }
        return MeshRange(firstVertex: start, vertexCount: out.count - start)
    }

    private static func buildHorizonRing(_ ring: [MountainVertex], into out: inout [MeshVertex]) -> MeshRange {
        let start = out.count
        let rInner: Float = 290
        let rOuter: Float = 365
        let hScale: Float = 96.0
        let n = ring.count
        for i in 0..<n {
            let a = ring[i]
            let b = ring[(i + 1) % n]
            let ca = cosf(a.angle), sa = sinf(a.angle)
            let cb = cosf(b.angle), sb = sinf(b.angle)

            let in0 = SIMD3<Float>(sa * rInner, -2, ca * rInner)
            let in1 = SIMD3<Float>(sb * rInner, -2, cb * rInner)
            let pk0 = SIMD3<Float>(sa * (rInner + 28), a.height * hScale, ca * (rInner + 28))
            let pk1 = SIMD3<Float>(sb * (rInner + 28), b.height * hScale, cb * (rInner + 28))
            let ot0 = SIMD3<Float>(sa * rOuter, -2, ca * rOuter)
            let ot1 = SIMD3<Float>(sb * rOuter, -2, cb * rOuter)

            addQuad(in0, pk0, pk1, in1, into: &out)
            addQuad(pk0, ot0, ot1, pk1, into: &out)
        }
        return MeshRange(firstVertex: start, vertexCount: out.count - start)
    }
}
