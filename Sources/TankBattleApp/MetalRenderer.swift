import BBCFrame
import CoreGraphics
import Foundation
import Metal
import simd
import TankBattleCore

/// Dual-mode renderer:
/// - Classic 1984 BBC Micro wireframe `PixelBuffer`
/// - 2027 PS5-style HDR PBR Metal renderer with AO-baked Blender models, dual shadow cascades,
///   separable Gaussian bloom, ACES Filmic tone mapping, 3D debris chunks, and cracked ballistic glass.
final class MetalRenderer {
    let device: MTLDevice
    private let queue: MTLCommandQueue

    private let skyPipeline: MTLRenderPipelineState
    private let shadowAssetPipeline: MTLRenderPipelineState
    private let shadowSimplePipeline: MTLRenderPipelineState
    private let pbrAssetPipeline: MTLRenderPipelineState
    private let pbrSimplePipeline: MTLRenderPipelineState
    private let particlePipeline: MTLRenderPipelineState
    private let bloomExtractPipeline: MTLRenderPipelineState
    private let bloomBlurPipeline: MTLRenderPipelineState
    private let tonemapPipeline: MTLRenderPipelineState

    private let depthWrite: MTLDepthStencilState
    private let depthNone: MTLDepthStencilState
    private let depthReadOnly: MTLDepthStencilState
    private let shadowSampler: MTLSamplerState

    private let procedural: MeshBuilder
    private let proceduralVB: MTLBuffer
    private let assets: AssetMeshBank?

    private let nearShadow: MTLTexture
    private let farShadow: MTLTexture
    private var hdrTargets: (msaa: MTLTexture, depth: MTLTexture, resolve: MTLTexture, ldr: MTLTexture, bloomA: MTLTexture, bloomB: MTLTexture)?
    private let titleBlur: TitleBlur

    private struct FrameUniforms {
        var viewProj = simd_float4x4()
        var nearLightVP = simd_float4x4()
        var farLightVP = simd_float4x4()
        var cameraPos = SIMD4<Float>()
        var sunDir = SIMD4<Float>()
        var sunColor = SIMD4<Float>()
        var flashPos = SIMD4<Float>()
        var explosionPos = SIMD4<Float>()
        var cameraRight = SIMD4<Float>()
        var cameraUp = SIMD4<Float>()
        var cameraForward = SIMD4<Float>()
    }

    private struct InstanceData {
        var model = simd_float4x4()
        var tint = SIMD4<Float>()
        var flags = SIMD4<Float>()
    }

    private struct ParticleInst {
        var posSize = SIMD4<Float>()
        var color = SIMD4<Float>()
    }

    struct CameraOverride {
        var eye: SIMD3<Float>
        var target: SIMD3<Float>
        var fovY: Float
        var hidePlayerBarrel: Bool
    }

    private static let msaaSamples = 4

    init?(world: WorldMap) {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue() else { return nil }
        self.device = device
        self.queue = queue
        self.titleBlur = TitleBlur(device: device)
        self.assets = AssetMeshBank(device: device)

        self.procedural = MeshBuilder(world: world)
        guard let vb = device.makeBuffer(bytes: procedural.vertices, length: procedural.vertices.count * MemoryLayout<MeshVertex>.stride) else {
            return nil
        }
        self.proceduralVB = vb

        func makeShadow() -> MTLTexture? {
            let sd = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth32Float, width: 2048, height: 2048, mipmapped: false)
            sd.usage = [.renderTarget, .shaderRead]
            sd.storageMode = .private
            return device.makeTexture(descriptor: sd)
        }
        guard let ns = makeShadow(), let fs = makeShadow() else { return nil }
        self.nearShadow = ns
        self.farShadow = fs

        let ss = MTLSamplerDescriptor()
        ss.minFilter = .linear
        ss.magFilter = .linear
        ss.sAddressMode = .clampToEdge
        ss.tAddressMode = .clampToEdge
        guard let samp = device.makeSamplerState(descriptor: ss) else { return nil }
        self.shadowSampler = samp

        do {
            let lib = try device.makeLibrary(source: tankShadersMSL, options: nil)

            let simpleVD = MTLVertexDescriptor()
            simpleVD.attributes[0].format = .float3
            simpleVD.attributes[0].offset = 0
            simpleVD.attributes[0].bufferIndex = 0
            simpleVD.attributes[1].format = .float3
            simpleVD.attributes[1].offset = MemoryLayout<SIMD3<Float>>.stride
            simpleVD.attributes[1].bufferIndex = 0
            simpleVD.layouts[0].stride = MemoryLayout<MeshVertex>.stride

            let assetVD = MTLVertexDescriptor()
            assetVD.attributes[0].format = .float3
            assetVD.attributes[0].offset = MemoryLayout<AssetVertex>.offset(of: \.position)!
            assetVD.attributes[0].bufferIndex = 0
            assetVD.attributes[1].format = .float3
            assetVD.attributes[1].offset = MemoryLayout<AssetVertex>.offset(of: \.normal)!
            assetVD.attributes[1].bufferIndex = 0
            assetVD.attributes[2].format = .uint
            assetVD.attributes[2].offset = MemoryLayout<AssetVertex>.offset(of: \.materialIndex)!
            assetVD.attributes[2].bufferIndex = 0
            assetVD.attributes[3].format = .float
            assetVD.attributes[3].offset = MemoryLayout<AssetVertex>.offset(of: \.ao)!
            assetVD.attributes[3].bufferIndex = 0
            assetVD.layouts[0].stride = MemoryLayout<AssetVertex>.stride

            let skyDesc = MTLRenderPipelineDescriptor()
            skyDesc.vertexFunction = lib.makeFunction(name: "sky_vs")
            skyDesc.fragmentFunction = lib.makeFunction(name: "sky_fs")
            skyDesc.colorAttachments[0].pixelFormat = .rgba16Float
            skyDesc.depthAttachmentPixelFormat = .depth32Float
            skyDesc.rasterSampleCount = Self.msaaSamples
            self.skyPipeline = try device.makeRenderPipelineState(descriptor: skyDesc)

            let shaDesc = MTLRenderPipelineDescriptor()
            shaDesc.vertexFunction = lib.makeFunction(name: "shadow_asset_vs")
            shaDesc.vertexDescriptor = assetVD
            shaDesc.depthAttachmentPixelFormat = .depth32Float
            self.shadowAssetPipeline = try device.makeRenderPipelineState(descriptor: shaDesc)

            let shsDesc = MTLRenderPipelineDescriptor()
            shsDesc.vertexFunction = lib.makeFunction(name: "shadow_simple_vs")
            shsDesc.vertexDescriptor = simpleVD
            shsDesc.depthAttachmentPixelFormat = .depth32Float
            self.shadowSimplePipeline = try device.makeRenderPipelineState(descriptor: shsDesc)

            let pbraDesc = MTLRenderPipelineDescriptor()
            pbraDesc.vertexFunction = lib.makeFunction(name: "pbr_asset_vs")
            pbraDesc.fragmentFunction = lib.makeFunction(name: "pbr_fs")
            pbraDesc.vertexDescriptor = assetVD
            pbraDesc.colorAttachments[0].pixelFormat = .rgba16Float
            pbraDesc.depthAttachmentPixelFormat = .depth32Float
            pbraDesc.rasterSampleCount = Self.msaaSamples
            self.pbrAssetPipeline = try device.makeRenderPipelineState(descriptor: pbraDesc)

            let pbrsDesc = MTLRenderPipelineDescriptor()
            pbrsDesc.vertexFunction = lib.makeFunction(name: "pbr_simple_vs")
            pbrsDesc.fragmentFunction = lib.makeFunction(name: "pbr_fs")
            pbrsDesc.vertexDescriptor = simpleVD
            pbrsDesc.colorAttachments[0].pixelFormat = .rgba16Float
            pbrsDesc.depthAttachmentPixelFormat = .depth32Float
            pbrsDesc.rasterSampleCount = Self.msaaSamples
            self.pbrSimplePipeline = try device.makeRenderPipelineState(descriptor: pbrsDesc)

            let partDesc = MTLRenderPipelineDescriptor()
            partDesc.vertexFunction = lib.makeFunction(name: "particle_vs")
            partDesc.fragmentFunction = lib.makeFunction(name: "particle_fs")
            partDesc.colorAttachments[0].pixelFormat = .rgba16Float
            partDesc.colorAttachments[0].isBlendingEnabled = true
            partDesc.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
            partDesc.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
            partDesc.colorAttachments[0].sourceAlphaBlendFactor = .one
            partDesc.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
            partDesc.depthAttachmentPixelFormat = .depth32Float
            partDesc.rasterSampleCount = Self.msaaSamples
            self.particlePipeline = try device.makeRenderPipelineState(descriptor: partDesc)

            func makePost(_ frag: String, format: MTLPixelFormat) throws -> MTLRenderPipelineState {
                let d = MTLRenderPipelineDescriptor()
                d.vertexFunction = lib.makeFunction(name: "post_vs")
                d.fragmentFunction = lib.makeFunction(name: frag)
                d.colorAttachments[0].pixelFormat = format
                return try device.makeRenderPipelineState(descriptor: d)
            }
            self.bloomExtractPipeline = try makePost("bloom_extract_fs", format: .rgba16Float)
            self.bloomBlurPipeline = try makePost("bloom_blur_fs", format: .rgba16Float)
            self.tonemapPipeline = try makePost("tonemap_fs", format: .bgra8Unorm_srgb)

            let dw = MTLDepthStencilDescriptor()
            dw.depthCompareFunction = .lessEqual
            dw.isDepthWriteEnabled = true
            self.depthWrite = device.makeDepthStencilState(descriptor: dw)!

            let dn = MTLDepthStencilDescriptor()
            dn.depthCompareFunction = .always
            dn.isDepthWriteEnabled = false
            self.depthNone = device.makeDepthStencilState(descriptor: dn)!

            let dr = MTLDepthStencilDescriptor()
            dr.depthCompareFunction = .lessEqual
            dr.isDepthWriteEnabled = false
            self.depthReadOnly = device.makeDepthStencilState(descriptor: dr)!
        } catch {
            NSLog("TankBattle Metal init failed: %@", String(describing: error))
            return nil
        }
    }

    private func ensureTargets(width: Int, height: Int) -> (msaa: MTLTexture, depth: MTLTexture, resolve: MTLTexture, ldr: MTLTexture, bloomA: MTLTexture, bloomB: MTLTexture)? {
        if let t = hdrTargets, t.ldr.width == width, t.ldr.height == height { return t }
        let msaaD = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: width, height: height, mipmapped: false)
        msaaD.textureType = .type2DMultisample
        msaaD.sampleCount = Self.msaaSamples
        msaaD.usage = .renderTarget
        msaaD.storageMode = .private

        let depthD = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth32Float, width: width, height: height, mipmapped: false)
        depthD.textureType = .type2DMultisample
        depthD.sampleCount = Self.msaaSamples
        depthD.usage = .renderTarget
        depthD.storageMode = .private

        let resD = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: width, height: height, mipmapped: false)
        resD.usage = [.renderTarget, .shaderRead]
        resD.storageMode = .private

        let ldrD = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: width, height: height, mipmapped: false)
        ldrD.usage = [.renderTarget, .shaderRead, .shaderWrite]
        ldrD.storageMode = .shared

        let bw = max(64, width / 2)
        let bh = max(48, height / 2)
        let blD = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: bw, height: bh, mipmapped: false)
        blD.usage = [.renderTarget, .shaderRead]
        blD.storageMode = .private

        guard let msaa = device.makeTexture(descriptor: msaaD),
              let depth = device.makeTexture(descriptor: depthD),
              let resolve = device.makeTexture(descriptor: resD),
              let ldr = device.makeTexture(descriptor: ldrD),
              let bloomA = device.makeTexture(descriptor: blD),
              let bloomB = device.makeTexture(descriptor: blD) else { return nil }
        hdrTargets = (msaa, depth, resolve, ldr, bloomA, bloomB)
        return hdrTargets
    }

    func renderPicture(
        sim: Simulation,
        bbcRenderer: BBCRenderer,
        isHiRes: Bool,
        width: Int,
        height: Int,
        blurForTitle: Bool,
        cameraOverride: CameraOverride? = nil
    ) -> CGImage? {
        if !isHiRes {
            bbcRenderer.render(sim: sim)
            return cgImageFromPixelBuffer(bbcRenderer.buffer)
        }

        guard let t = ensureTargets(width: max(320, width), height: max(240, height)),
              let cmd = queue.makeCommandBuffer() else {
            return nil
        }

        var uniforms = makeUniforms(sim: sim, width: t.ldr.width, height: t.ldr.height, override: cameraOverride)

        // Procedural instances (ground, horizon, glowing shells, debris chunks).
        let ground: [InstanceData] = [
            InstanceData(model: matrix_identity_float4x4, tint: SIMD4(0.56, 0.39, 0.25, 0.90), flags: SIMD4(0.0, 0.0, 2.0, 0.0))
        ]
        let horizon: [InstanceData] = [
            InstanceData(model: matrix_identity_float4x4, tint: SIMD4(0.24, 0.16, 0.14, 0.95), flags: SIMD4(0.0, 0.0, 3.0, 0.0))
        ]
        var shells: [InstanceData] = []
        for s in sim.shells {
            let yaw = atan2f(s.vx, s.vz)
            let sm = trs(SIMD3(s.x, s.y, s.z), yaw: yaw, scale: SIMD3(1, 1, 1.35))
            let col = s.fromPlayer ? SIMD4<Float>(1.0, 0.88, 0.50, 0.2) : SIMD4<Float>(1.0, 0.28, 0.12, 0.2)
            shells.append(InstanceData(model: sm, tint: col, flags: SIMD4(0.0, 4.2, 4.0, 0.0)))
        }
        var debrisInst: [InstanceData] = []
        for d in sim.debris {
            let m = trs(SIMD3(d.x, d.y, d.z), yaw: d.rotY, scale: SIMD3(d.size * 1.4, d.size * 0.5, d.size)) * rotX(d.rotX)
            let fade = max(0, 1.0 - d.age / max(d.duration, 0.01))
            let col = d.isHot ? SIMD4<Float>(1.0, 0.42, 0.12, 0.4) : SIMD4<Float>(0.22, 0.23, 0.20, 0.55)
            let emit: Float = d.isHot ? fade * 3.0 : 0.0
            debrisInst.append(InstanceData(model: m, tint: col, flags: SIMD4(0.75, emit, 0.0, 0.0)))
        }

        // Asset instances (AO-baked Blender models!).
        var assetBatches: [AssetMeshKind: [InstanceData]] = [:]
        func push(_ kind: AssetMeshKind, _ inst: InstanceData) {
            assetBatches[kind, default: []].append(inst)
        }

        for obs in sim.world.obstacles {
            let m = trs(SIMD3(obs.x, 0, obs.z), yaw: obs.yaw, scale: SIMD3(obs.radius, obs.height, obs.radius))
            let inst = InstanceData(model: m, tint: SIMD4(1, 1, 1, -1), flags: SIMD4(-1, 0, 1, 1))
            switch obs.kind {
            case .pyramid:  push(.pyramid, inst)
            case .cube:     push(.bunker, inst)
            case .monolith: push(.monolith, inst)
            }
        }

        for e in sim.enemies where e.alive {
            if e.kind == .missile {
                let m = trs(SIMD3(e.x, e.y, e.z), yaw: e.heading, scale: SIMD3(1, 1, 1))
                let glow: Float = fmodf(sim.time * 12, 1) < 0.5 ? 2.2 : 0.4
                push(.missile, InstanceData(model: m, tint: SIMD4(1, 1, 1, -1), flags: SIMD4(-1, glow, 0, 1)))
                continue
            }
            if e.kind == .saucer {
                let m = trs(SIMD3(e.x, e.y, e.z), yaw: e.treadPhase, scale: SIMD3(1, 1, 1))
                push(.saucer, InstanceData(model: m, tint: SIMD4(1, 1, 1, -1), flags: SIMD4(-1, 1.4, 0, 1)))
                continue
            }
            let m = trs(SIMD3(e.x, 0, e.z), yaw: e.heading, scale: SIMD3(1, 1, 1))
            let telGlow: Float = (e.telegraphTimer > 0 && fmodf(sim.time * 16, 1) < 0.55) ? 3.2 : 0.0
            let bodyTint = telGlow > 0 ? SIMD4<Float>(1.15, 0.92, 0.85, -1) : SIMD4<Float>(1, 1, 1, -1)
            let isSuper = e.kind == .supertank
            push(isSuper ? .supertankHull : .hull, InstanceData(model: m, tint: bodyTint, flags: SIMD4(-1, telGlow * 0.4, 0, 1)))
            push(isSuper ? .supertankTurret : .turret, InstanceData(model: m, tint: bodyTint, flags: SIMD4(-1, telGlow, 0, 1)))
            let bm = m * trs(SIMD3(0, 1.72, 1.0 - e.recoil * 0.72), yaw: 0, scale: SIMD3(1, 1, 1))
            push(.barrel, InstanceData(model: bm, tint: telGlow > 0 ? SIMD4(2.2, 0.95, 0.45, 0.25) : SIMD4(1, 1, 1, -1), flags: SIMD4(-1, telGlow, 0, 1)))
        }

        // Player's own recoiling gun barrel during gameplay.
        if (sim.mode == .playing || sim.mode == .paused) && cameraOverride?.hidePlayerBarrel != true {
            let pm = trs(SIMD3(sim.player.x, 0, sim.player.z), yaw: sim.player.heading, scale: SIMD3(1, 1, 1))
            let bm = pm * trs(SIMD3(0, 1.38, 1.25 - sim.player.recoil * 0.68), yaw: 0, scale: SIMD3(0.84, 0.84, 0.95)) * rotX(sim.player.pitchRock)
            push(.barrel, InstanceData(model: bm, tint: SIMD4(1, 1, 1, -1), flags: SIMD4(-1, 0, 0, 1)))
        }

        // Particles
        var particles: [ParticleInst] = []
        particles.reserveCapacity(sim.puffs.count + 2)
        if sim.player.muzzleFlash > 0.08 && cameraOverride?.hidePlayerBarrel != true {
            let mx = sim.player.x + sim.player.forwardX * 5.0
            let mz = sim.player.z + sim.player.forwardZ * 5.0
            particles.append(ParticleInst(
                posSize: SIMD4(mx, 1.82, mz, 1.3 + sim.player.muzzleFlash * 2.1),
                color: SIMD4(3.2, 1.85, 0.55, sim.player.muzzleFlash * 0.92)
            ))
        }
        for p in sim.puffs {
            let pt = p.age / max(p.duration, 0.01)
            let fade = max(0, 1.0 - pt)
            let col: SIMD4<Float>
            if p.isFire {
                col = SIMD4(2.8, max(0.32, 1.9 - pt * 1.65), max(0.05, 0.55 - pt * 0.5), fade * 0.92)
            } else {
                let shade: Float = 0.48 - pt * 0.16
                col = SIMD4(shade, shade * 0.78, shade * 0.62, fade * 0.44)
            }
            particles.append(ParticleInst(posSize: SIMD4(p.x, p.y, p.z, p.size), color: col))
        }

        // 1. Dual-cascade shadow passes (near & far).
        encodeShadowPass(cmd, texture: nearShadow, lightVP: &uniforms.nearLightVP, assetBatches: assetBatches, debris: debrisInst)
        encodeShadowPass(cmd, texture: farShadow, lightVP: &uniforms.farLightVP, assetBatches: assetBatches, debris: debrisInst)

        // 2. Main HDR PBR pass (4x MSAA -> resolve .rgba16Float).
        let cp = MTLRenderPassDescriptor()
        cp.colorAttachments[0].texture = t.msaa
        cp.colorAttachments[0].resolveTexture = t.resolve
        cp.colorAttachments[0].loadAction = .clear
        cp.colorAttachments[0].clearColor = MTLClearColor(red: 0.05, green: 0.04, blue: 0.06, alpha: 1)
        cp.colorAttachments[0].storeAction = .multisampleResolve
        cp.depthAttachment.texture = t.depth
        cp.depthAttachment.loadAction = .clear
        cp.depthAttachment.clearDepth = 1.0
        cp.depthAttachment.storeAction = .dontCare

        if let enc = cmd.makeRenderCommandEncoder(descriptor: cp) {
            enc.setRenderPipelineState(skyPipeline)
            enc.setDepthStencilState(depthNone)
            enc.setFragmentBytes(&uniforms, length: MemoryLayout<FrameUniforms>.stride, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)

            // Procedural ground, horizon, shells & debris.
            enc.setRenderPipelineState(pbrSimplePipeline)
            enc.setDepthStencilState(depthWrite)
            enc.setCullMode(.none)
            enc.setVertexBuffer(proceduralVB, offset: 0, index: 0)
            enc.setVertexBytes(&uniforms, length: MemoryLayout<FrameUniforms>.stride, index: 1)
            enc.setFragmentBytes(&uniforms, length: MemoryLayout<FrameUniforms>.stride, index: 0)
            enc.setFragmentTexture(nearShadow, index: 0)
            enc.setFragmentTexture(farShadow, index: 1)
            enc.setFragmentSamplerState(shadowSampler, index: 0)

            drawSimple(enc, procedural.groundRange, ground)
            drawSimple(enc, procedural.horizonRange, horizon)
            drawSimple(enc, procedural.shellRange, shells)
            drawSimple(enc, procedural.shellRange, debrisInst)

            // AO-baked Blender models!
            if let assets {
                enc.setRenderPipelineState(pbrAssetPipeline)
                enc.setVertexBuffer(assets.vertexBuffer, offset: 0, index: 0)
                enc.setVertexBytes(&uniforms, length: MemoryLayout<FrameUniforms>.stride, index: 1)
                enc.setVertexBuffer(assets.materialBuffer, offset: 0, index: 3)
                for kind in AssetMeshKind.allCases {
                    guard let items = assetBatches[kind], !items.isEmpty else { continue }
                    let r = assets.meshes[kind.rawValue]
                    enc.setVertexBytes(items, length: items.count * MemoryLayout<InstanceData>.stride, index: 2)
                    enc.drawIndexedPrimitives(
                        type: .triangle,
                        indexCount: r.indexCount,
                        indexType: .uint32,
                        indexBuffer: assets.indexBuffer,
                        indexBufferOffset: r.firstIndex * 4,
                        instanceCount: items.count,
                        baseVertex: r.baseVertex,
                        baseInstance: 0
                    )
                }
            }

            // Soft HDR particles.
            if !particles.isEmpty {
                enc.setRenderPipelineState(particlePipeline)
                enc.setDepthStencilState(depthReadOnly)
                enc.setVertexBytes(&uniforms, length: MemoryLayout<FrameUniforms>.stride, index: 1)
                enc.setVertexBytes(particles, length: particles.count * MemoryLayout<ParticleInst>.stride, index: 2)
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: particles.count)
            }
            enc.endEncoding()
        }

        // 3. Separable Gaussian Bloom pass.
        let bp1 = MTLRenderPassDescriptor()
        bp1.colorAttachments[0].texture = t.bloomA
        bp1.colorAttachments[0].loadAction = .dontCare
        bp1.colorAttachments[0].storeAction = .store
        if let enc = cmd.makeRenderCommandEncoder(descriptor: bp1) {
            enc.setRenderPipelineState(bloomExtractPipeline)
            enc.setFragmentTexture(t.resolve, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            enc.endEncoding()
        }

        var dirH = SIMD2<Float>(1.6 / Float(t.bloomA.width), 0)
        var dirV = SIMD2<Float>(0, 1.6 / Float(t.bloomA.height))
        let bpH = MTLRenderPassDescriptor()
        bpH.colorAttachments[0].texture = t.bloomB
        bpH.colorAttachments[0].loadAction = .dontCare
        bpH.colorAttachments[0].storeAction = .store
        if let enc = cmd.makeRenderCommandEncoder(descriptor: bpH) {
            enc.setRenderPipelineState(bloomBlurPipeline)
            enc.setFragmentTexture(t.bloomA, index: 0)
            enc.setFragmentBytes(&dirH, length: MemoryLayout<SIMD2<Float>>.stride, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            enc.endEncoding()
        }

        let bpV = MTLRenderPassDescriptor()
        bpV.colorAttachments[0].texture = t.bloomA
        bpV.colorAttachments[0].loadAction = .dontCare
        bpV.colorAttachments[0].storeAction = .store
        if let enc = cmd.makeRenderCommandEncoder(descriptor: bpV) {
            enc.setRenderPipelineState(bloomBlurPipeline)
            enc.setFragmentTexture(t.bloomB, index: 0)
            enc.setFragmentBytes(&dirV, length: MemoryLayout<SIMD2<Float>>.stride, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            enc.endEncoding()
        }

        // 4. Final ACES Filmic tonemap + bloom composite + vignette + cracked glass into shared LDR texture.
        let tp = MTLRenderPassDescriptor()
        tp.colorAttachments[0].texture = t.ldr
        tp.colorAttachments[0].loadAction = .dontCare
        tp.colorAttachments[0].storeAction = .store
        if let enc = cmd.makeRenderCommandEncoder(descriptor: tp) {
            enc.setRenderPipelineState(tonemapPipeline)
            enc.setFragmentTexture(t.resolve, index: 0)
            enc.setFragmentTexture(t.bloomA, index: 1)
            enc.setFragmentBytes(&uniforms, length: MemoryLayout<FrameUniforms>.stride, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            enc.endEncoding()
        }

        if blurForTitle {
            let blurred = titleBlur.encode(t.ldr, in: cmd)
            if blurred !== t.ldr, let blit = cmd.makeBlitCommandEncoder() {
                blit.copy(
                    from: blurred, sourceSlice: 0, sourceLevel: 0,
                    sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                    sourceSize: MTLSize(width: t.ldr.width, height: t.ldr.height, depth: 1),
                    to: t.ldr, destinationSlice: 0, destinationLevel: 0,
                    destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0)
                )
                blit.endEncoding()
            }
        }

        cmd.commit()
        cmd.waitUntilCompleted()

        return cgImageFromTexture(t.ldr)
    }

    private func encodeShadowPass(
        _ cmd: MTLCommandBuffer,
        texture: MTLTexture,
        lightVP: inout simd_float4x4,
        assetBatches: [AssetMeshKind: [InstanceData]],
        debris: [InstanceData]
    ) {
        let sp = MTLRenderPassDescriptor()
        sp.depthAttachment.texture = texture
        sp.depthAttachment.loadAction = .clear
        sp.depthAttachment.clearDepth = 1.0
        sp.depthAttachment.storeAction = .store
        guard let enc = cmd.makeRenderCommandEncoder(descriptor: sp) else { return }
        enc.setDepthStencilState(depthWrite)
        enc.setCullMode(.none)

        if let assets {
            enc.setRenderPipelineState(shadowAssetPipeline)
            enc.setVertexBuffer(assets.vertexBuffer, offset: 0, index: 0)
            enc.setVertexBytes(&lightVP, length: MemoryLayout<simd_float4x4>.stride, index: 1)
            for kind in AssetMeshKind.allCases {
                guard let items = assetBatches[kind], !items.isEmpty else { continue }
                let r = assets.meshes[kind.rawValue]
                enc.setVertexBytes(items, length: items.count * MemoryLayout<InstanceData>.stride, index: 2)
                enc.drawIndexedPrimitives(
                    type: .triangle,
                    indexCount: r.indexCount,
                    indexType: .uint32,
                    indexBuffer: assets.indexBuffer,
                    indexBufferOffset: r.firstIndex * 4,
                    instanceCount: items.count,
                    baseVertex: r.baseVertex,
                    baseInstance: 0
                )
            }
        }

        if !debris.isEmpty {
            enc.setRenderPipelineState(shadowSimplePipeline)
            enc.setVertexBuffer(proceduralVB, offset: 0, index: 0)
            enc.setVertexBytes(&lightVP, length: MemoryLayout<simd_float4x4>.stride, index: 1)
            drawSimple(enc, procedural.shellRange, debris)
        }
        enc.endEncoding()
    }

    private func drawSimple(_ enc: MTLRenderCommandEncoder, _ range: MeshRange, _ items: [InstanceData]) {
        guard !items.isEmpty, range.vertexCount > 0 else { return }
        enc.setVertexBytes(items, length: items.count * MemoryLayout<InstanceData>.stride, index: 2)
        enc.drawPrimitives(type: .triangle, vertexStart: range.firstVertex, vertexCount: range.vertexCount, instanceCount: items.count)
    }

    private func makeUniforms(sim: Simulation, width: Int, height: Int, override: CameraOverride?) -> FrameUniforms {
        let p = sim.player
        let aspect = Float(width) / Float(max(1, height))
        let eye: SIMD3<Float>
        let forward: SIMD3<Float>
        let fovY: Float
        if let ov = override {
            eye = ov.eye
            forward = simd_normalize(ov.target - ov.eye)
            fovY = ov.fovY
        } else {
            let shakeX = p.screenShake > 0 ? sinf(sim.time * 67) * p.screenShake * 0.22 : 0
            let shakeY = p.screenShake > 0 ? cosf(sim.time * 59) * p.screenShake * 0.16 : 0
            eye = SIMD3<Float>(p.x + p.rightX * shakeX, 2.68 + shakeY, p.z + p.rightZ * shakeX)
            forward = simd_normalize(SIMD3<Float>(p.forwardX, p.pitchRock * 0.6, p.forwardZ))
            fovY = 0.96
        }

        let right = simd_normalize(simd_cross(SIMD3<Float>(0, 1, 0), forward))
        let up = simd_cross(forward, right)

        let view = lookAt(eye: eye, target: eye + forward * 20, up: SIMD3(0, 1, 0))
        let proj = perspective(fovY: fovY, aspect: aspect, near: 0.4, far: 620)
        let sunDir = simd_normalize(SIMD3<Float>(-0.62, 0.34, 0.71))

        let nearFocus = eye + forward * 28
        let nearLight = ortho(left: -46, right: 46, bottom: -46, top: 46, near: 10, far: 240)
            * lookAt(eye: SIMD3(nearFocus.x, 0, nearFocus.z) + sunDir * 120, target: SIMD3(nearFocus.x, 0, nearFocus.z), up: SIMD3(0, 1, 0))
        let farFocus = eye + forward * 58
        let farLight = ortho(left: -145, right: 145, bottom: -145, top: 145, near: 10, far: 360)
            * lookAt(eye: SIMD3(farFocus.x, 0, farFocus.z) + sunDir * 180, target: SIMD3(farFocus.x, 0, farFocus.z), up: SIMD3(0, 1, 0))

        var expPos = SIMD3<Float>(0, 0, 0)
        var expStrength: Float = 0
        if let latest = sim.explosions.last {
            let t = latest.age / max(latest.duration, 0.01)
            expPos = SIMD3(latest.x, latest.y + 1.5, latest.z)
            expStrength = max(0, 1.0 - t) * latest.scale
        }

        let flashPos = SIMD3<Float>(p.x + p.forwardX * 4.5, 2.0, p.z + p.forwardZ * 4.5)

        var u = FrameUniforms()
        u.viewProj = proj * view
        u.nearLightVP = nearLight
        u.farLightVP = farLight
        u.cameraPos = SIMD4(eye, sim.time)
        u.sunDir = SIMD4(sunDir, p.muzzleFlash)
        u.sunColor = SIMD4(2.55, 1.62, 1.02, 0.0028)
        u.flashPos = SIMD4(flashPos, expStrength)
        u.explosionPos = SIMD4(expPos, aspect)
        u.cameraRight = SIMD4(right, p.hitFlash)
        u.cameraUp = SIMD4(up, Float(sim.mode == .title ? 0 : p.crackLevel))
        u.cameraForward = SIMD4(forward, p.pitchRock)
        return u
    }

    private func cgImageFromPixelBuffer(_ fb: PixelBuffer) -> CGImage? {
        let count = fb.width * fb.height * 4
        let data = fb.pixels.withUnsafeBytes { Data(bytes: $0.baseAddress!, count: count) }
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(
            width: fb.width, height: fb.height,
            bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: fb.width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        )
    }

    private func cgImageFromTexture(_ tex: MTLTexture) -> CGImage? {
        let w = tex.width, h = tex.height
        let bpr = w * 4
        var bytes = [UInt8](repeating: 0, count: bpr * h)
        tex.getBytes(&bytes, bytesPerRow: bpr, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        let data = Data(bytes)
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(
            width: w, height: h,
            bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: bpr,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
        )
    }
}

private func trs(_ pos: SIMD3<Float>, yaw: Float, scale: SIMD3<Float>) -> simd_float4x4 {
    let c = cosf(yaw), s = sinf(yaw)
    return simd_float4x4(columns: (
        SIMD4(c * scale.x, 0, -s * scale.x, 0),
        SIMD4(0, scale.y, 0, 0),
        SIMD4(s * scale.z, 0, c * scale.z, 0),
        SIMD4(pos.x, pos.y, pos.z, 1)
    ))
}

private func rotX(_ angle: Float) -> simd_float4x4 {
    let c = cosf(angle), s = sinf(angle)
    return simd_float4x4(columns: (
        SIMD4(1, 0, 0, 0),
        SIMD4(0, c, s, 0),
        SIMD4(0, -s, c, 0),
        SIMD4(0, 0, 0, 1)
    ))
}

private func lookAt(eye: SIMD3<Float>, target: SIMD3<Float>, up: SIMD3<Float>) -> simd_float4x4 {
    let z = simd_normalize(target - eye)
    let x = simd_normalize(simd_cross(up, z))
    let y = simd_cross(z, x)
    return simd_float4x4(columns: (
        SIMD4(x.x, y.x, z.x, 0),
        SIMD4(x.y, y.y, z.y, 0),
        SIMD4(x.z, y.z, z.z, 0),
        SIMD4(-simd_dot(x, eye), -simd_dot(y, eye), -simd_dot(z, eye), 1)
    ))
}

private func perspective(fovY: Float, aspect: Float, near: Float, far: Float) -> simd_float4x4 {
    let f = 1.0 / tanf(fovY * 0.5)
    let q = far / (far - near)
    return simd_float4x4(columns: (
        SIMD4(f / aspect, 0, 0, 0),
        SIMD4(0, f, 0, 0),
        SIMD4(0, 0, q, 1),
        SIMD4(0, 0, -q * near, 0)
    ))
}

private func ortho(left: Float, right: Float, bottom: Float, top: Float, near: Float, far: Float) -> simd_float4x4 {
    let sx = 2.0 / (right - left)
    let sy = 2.0 / (top - bottom)
    let sz = 1.0 / (far - near)
    return simd_float4x4(columns: (
        SIMD4(sx, 0, 0, 0),
        SIMD4(0, sy, 0, 0),
        SIMD4(0, 0, sz, 0),
        SIMD4(-(right + left) / (right - left), -(top + bottom) / (top - bottom), -near * sz, 1)
    ))
}
