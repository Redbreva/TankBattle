import BBCIconMask
import CoreGraphics
import Foundation
import ImageIO
import TankBattleCore
import UniformTypeIdentifiers

enum Snapshot {
    static func writePNG(_ image: CGImage, to url: URL) throws {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw NSError(domain: "TankBattle", code: 1, userInfo: [NSLocalizedDescriptionKey: "Cannot create PNG destination"])
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else {
            throw NSError(domain: "TankBattle", code: 2, userInfo: [NSLocalizedDescriptionKey: "Cannot finalize PNG"])
        }
    }

    static func renderFrame(
        sim: Simulation,
        renderer: MetalRenderer,
        bbc: BBCRenderer,
        hud: HUDOverlay,
        controller: InputManager,
        isHiRes: Bool,
        width: Int = 1024,
        height: Int = 832
    ) -> CGImage? {
        guard let ctx = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        let pic = renderer.renderPicture(
            sim: sim, bbcRenderer: bbc, isHiRes: isHiRes,
            width: 1024, height: 768, blurForTitle: isHiRes && sim.mode == .title
        )
        hud.draw(
            into: ctx,
            viewSize: CGSize(width: width, height: height),
            worldImage: pic,
            sim: sim,
            isHiRes: isHiRes,
            soundOn: true,
            musicOn: true,
            controller: controller.session,
            stripHover: nil
        )
        return ctx.makeImage()
    }

    static func exportAll(to dir: URL) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let sim = Simulation()
        guard let renderer = MetalRenderer(world: sim.world) else {
            throw NSError(domain: "TankBattle", code: 3, userInfo: [NSLocalizedDescriptionKey: "Metal unavailable"])
        }
        let bbc = BBCRenderer()
        let hud = HUDOverlay()
        let input = InputManager()

        func snap(_ name: String, hiRes: Bool) throws {
            guard let img = renderFrame(sim: sim, renderer: renderer, bbc: bbc, hud: hud, controller: input, isHiRes: hiRes) else { return }
            try writePNG(img, to: dir.appendingPathComponent(name))
        }

        // Title screens
        sim.mode = .title
        try snap("title_bbc.png", hiRes: false)
        try snap("title_hires.png", hiRes: true)

        // Active gameplay (BBC vs Hi-Res, same exact moment)
        sim.startNewGame()
        sim.enemies[0].x = -8
        sim.enemies[0].z = 42
        sim.enemies[0].heading = Float.pi * 0.85
        for _ in 0..<24 { sim.step(dt: Simulation.fixedDT, input: PlayerInput()) }
        try snap("play_bbc.png", hiRes: false)
        try snap("play_hires.png", hiRes: true)

        // Action showcase: Saucer + telegraphing tank + incoming shell warning + explosion debris
        var saucer = EnemyTank(id: 200, kind: .saucer, x: 14, z: 48, heading: Float.pi * 0.5)
        saucer.y = 5.6
        sim.enemies.append(saucer)
        sim.enemies[0].telegraphTimer = 0.45
        sim.enemies[0].x = -7
        sim.enemies[0].z = 26
        sim.enemies[0].heading = Float.pi * 0.78
        sim.player.crackLevel = 1
        sim.shells.append(Shell(x: 4, y: 2.0, z: 36, vx: 0, vy: 0, vz: -42, fromPlayer: false))
        sim.statusMessage = "BONUS SAUCER"
        sim.statusMessageTimer = 2.0
        try snap("action_bbc.png", hiRes: false)
        try snap("action_hires.png", hiRes: true)

        // Hero close-up tank + saucer beauty shot
        sim.mode = .playing
        sim.player.crackLevel = 0
        sim.statusMessageTimer = 0
        sim.shells.removeAll()
        sim.enemies = [
            EnemyTank(id: 201, kind: .supertank, x: -7, z: 22, heading: Float.pi * 0.76),
            saucer,
        ]
        if let img = renderFrame(sim: sim, renderer: renderer, bbc: bbc, hud: hud, controller: input, isHiRes: true) {
            try writePNG(img, to: dir.appendingPathComponent("hero_hires.png"))
        }

        // Info pages
        sim.mode = .controls
        try snap("controls_f6.png", hiRes: true)
        sim.mode = .briefing
        try snap("briefing_f7.png", hiRes: true)

        // Paused
        sim.mode = .paused
        try snap("paused_hires.png", hiRes: true)
    }

    static func exportIcon(to path: String) throws {
        let sim = Simulation()
        sim.startNewGame()
        sim.mode = .title
        // Dramatic low-angle close-up hero 3/4 view of the Blender-authored tank filling the squircle.
        sim.player.x = 0; sim.player.z = 0; sim.player.heading = 0
        sim.enemies = [
            EnemyTank(id: 300, kind: .tank, x: 0, z: 12, heading: Float.pi * 0.78),
        ]
        sim.enemies[0].recoil = 0.15
        let cam = MetalRenderer.CameraOverride(
            eye: SIMD3<Float>(-3.6, 2.35, 0.5),
            target: SIMD3<Float>(0.8, 1.35, 12.2),
            fovY: 0.78,
            hidePlayerBarrel: true
        )
        guard let renderer = MetalRenderer(world: sim.world),
              let world = renderer.renderPicture(
                sim: sim, bbcRenderer: BBCRenderer(), isHiRes: true,
                width: 1024, height: 1024, blurForTitle: false, cameraOverride: cam
              ) else {
            throw NSError(domain: "TankBattle", code: 4, userInfo: [NSLocalizedDescriptionKey: "Icon render failed"])
        }
        BBCIconMask.renderImage(world, to: URL(fileURLWithPath: path))
    }
}
