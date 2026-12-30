import Foundation
import Metal
import simd

struct AssetVertex {
    var position: SIMD3<Float>
    var normal: SIMD3<Float>
    var materialIndex: UInt32
    var ao: Float
}

struct AssetMaterial {
    var colorRough = SIMD4<Float>()   // rgb, a = roughness
    var metalEmit = SIMD4<Float>()    // x = metallic, y = emissive, z = 0, w = 0
}

struct IndexedMeshRange {
    var firstIndex: Int
    var indexCount: Int
    var baseVertex: Int
}

enum AssetMeshKind: Int, CaseIterable {
    case hull = 0
    case turret = 1
    case barrel = 2
    case supertankHull = 3
    case supertankTurret = 4
    case missile = 5
    case saucer = 6
    case pyramid = 7
    case bunker = 8
    case monolith = 9
}

/// Loads `Resources/TankAssets.mesh` ("TNK1" format exported by `Blender/export_models.py`).
final class AssetMeshBank {
    let vertexBuffer: MTLBuffer
    let indexBuffer: MTLBuffer
    let materialBuffer: MTLBuffer
    let meshes: [IndexedMeshRange]

    init?(device: MTLDevice) {
        guard let url = Self.locateMeshURL(),
              let data = try? Data(contentsOf: url),
              data.count >= 12,
              data.prefix(4) == Data("TNK1".utf8) else {
            return nil
        }

        var at = 4
        func readU32() -> UInt32 {
            defer { at += 4 }
            return data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: at, as: UInt32.self).littleEndian }
        }
        func readF32() -> Float {
            Float(bitPattern: readU32())
        }

        let matCount = Int(readU32())
        var mats: [AssetMaterial] = []
        mats.reserveCapacity(matCount)
        for _ in 0..<matCount {
            let r = readF32(), g = readF32(), b = readF32()
            let rough = readF32(), metal = readF32(), emit = readF32()
            mats.append(AssetMaterial(colorRough: SIMD4(r, g, b, rough), metalEmit: SIMD4(metal, emit, 0, 0)))
        }

        let meshCount = Int(readU32())
        guard meshCount == AssetMeshKind.allCases.count else { return nil }
        var ranges: [IndexedMeshRange] = []
        var totalVerts = 0
        var totalIndices = 0
        for _ in 0..<meshCount {
            let vc = Int(readU32())
            let ic = Int(readU32())
            ranges.append(IndexedMeshRange(firstIndex: totalIndices, indexCount: ic, baseVertex: totalVerts))
            totalVerts += vc
            totalIndices += ic
        }

        let vStrideFile = 32 // 6*f32 + u32 + f32
        let expectedBytes = at + totalVerts * vStrideFile + totalIndices * 4
        guard data.count == expectedBytes else { return nil }

        // Repack into SIMD-aligned AssetVertex array for Metal.
        var verts: [AssetVertex] = []
        verts.reserveCapacity(totalVerts)
        for _ in 0..<totalVerts {
            let px = readF32(), py = readF32(), pz = readF32()
            let nx = readF32(), ny = readF32(), nz = readF32()
            let mi = readU32()
            let ao = readF32()
            verts.append(AssetVertex(position: SIMD3(px, py, pz), normal: SIMD3(nx, ny, nz), materialIndex: mi, ao: ao))
        }

        let idxStart = at
        var indices = [UInt32](repeating: 0, count: totalIndices)
        data.withUnsafeBytes { raw in
            indices.withUnsafeMutableBytes { dst in
                dst.copyBytes(from: UnsafeRawBufferPointer(start: raw.baseAddress! + idxStart, count: totalIndices * 4))
            }
        }

        guard let vb = device.makeBuffer(bytes: verts, length: verts.count * MemoryLayout<AssetVertex>.stride),
              let ib = device.makeBuffer(bytes: indices, length: indices.count * MemoryLayout<UInt32>.stride),
              let mb = device.makeBuffer(bytes: mats, length: mats.count * MemoryLayout<AssetMaterial>.stride) else {
            return nil
        }

        self.vertexBuffer = vb
        self.indexBuffer = ib
        self.materialBuffer = mb
        self.meshes = ranges
    }

    private static func locateMeshURL() -> URL? {
        if let url = Bundle.module.url(forResource: "TankAssets", withExtension: "mesh", subdirectory: "Resources") {
            return url
        }
        if let url = Bundle.module.url(forResource: "TankAssets", withExtension: "mesh") {
            return url
        }
        if let resURL = Bundle.main.resourceURL {
            let candidate = resURL
                .appendingPathComponent("TankBattle_TankBattleApp.bundle")
                .appendingPathComponent("Resources")
                .appendingPathComponent("TankAssets.mesh")
            if FileManager.default.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        return nil
    }
}
