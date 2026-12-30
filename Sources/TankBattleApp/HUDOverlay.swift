import BBCController
import BBCFrame
import CoreGraphics
import CoreText
import Foundation
import TankBattleCore

/// Composes the standard 1024×832 BBC frame: 4:3 picture (BBC wireframe or Hi-Res Metal 3D),
/// Hi-Res tactical HUD/radar/reticle, standard TitlePage/InfoPages, low-battery toast, and red F1–F12 strip.
final class HUDOverlay {
    private let stripPicture = StripPicture()
    private let hiResLogo: CGImage?

    private let titleRows: [BBCRGBA] = [
        BBCRGBA(1, 0.25, 0.15, 1),
        BBCRGBA(1, 0.35, 0.12, 1),
        BBCRGBA(1, 0.62, 0.12, 1),
        BBCRGBA(1, 0.85, 0.18, 1),
        BBCRGBA(0.42, 0.95, 0.35, 1),
        BBCRGBA(0.18, 0.90, 0.38, 1),
        BBCRGBA(0.12, 0.78, 0.30, 1),
        BBCRGBA(0.08, 0.55, 0.22, 1),
    ]

    init() {
        let style = TitleLogo.Style(
            fade: [
                (0.0, CGColor(srgbRed: 1.0, green: 0.92, blue: 0.62, alpha: 1)),
                (0.52, CGColor(srgbRed: 0.98, green: 0.54, blue: 0.16, alpha: 1)),
                (1.0, CGColor(srgbRed: 0.72, green: 0.18, blue: 0.08, alpha: 1)),
            ],
            glow: CGColor(srgbRed: 1.0, green: 0.42, blue: 0.10, alpha: 0.9),
            edge: CGColor(srgbRed: 0.04, green: 0.03, blue: 0.04, alpha: 1),
            spacing: 0.06
        )
        self.hiResLogo = TitleLogo.image("TANK BATTLE", width: 920, height: 220, style: style)
    }

    func buildStripKeys(sim: Simulation, isHiRes: Bool, soundOn: Bool, musicOn: Bool, controller: BBCControllerSession) -> [StripKey] {
        let f1: StripKey
        switch sim.mode {
        case .playing: f1 = StripKey(label: "F1", title: "PLAYING", state: .on)
        case .paused:  f1 = StripKey(label: "F1", title: "RESUME")
        default:       f1 = StripKey(label: "F1", title: "PLAY")
        }

        let f2 = StripKey(label: "F2", title: "PAUSE", state: sim.mode == .paused ? .on : (sim.mode == .playing ? .normal : .dim))
        let f3 = StripKey(label: "F3", title: "SOUND", status: soundOn ? "ON" : "OFF", state: soundOn ? .on : .normal)
        let f4 = StripKey(label: "F4", title: "MUSIC", status: musicOn ? "ON" : "OFF", state: musicOn ? .on : .normal)

        let infoAllowed = sim.mode == .title || sim.mode == .highScores || sim.mode == .controls || sim.mode == .briefing
        let f5 = StripKey(label: "F5", title: "HI-SCORES", state: sim.mode == .highScores ? .on : (infoAllowed ? .normal : .dim))
        let f6 = StripKey(label: "F6", title: "CONTROLS", state: sim.mode == .controls ? .on : (infoAllowed ? .normal : .dim))
        let f7 = StripKey(label: "F7", title: "BRIEFING", state: sim.mode == .briefing ? .on : (infoAllowed ? .normal : .dim))

        let f8Title = controller.mode.title
        let f8State: StripKey.State = controller.f8IsHighlighted ? .on : (controller.canToggleF8 ? .normal : .dim)
        let f8 = StripKey(label: "F8", title: "CONTROL", status: f8Title, state: f8State)

        let f9 = StripKey(label: "F9", title: "DRIVE", status: sim.driveMode.rawValue)
        let f10 = StripKey(label: "F10", title: "FULLSCRN")
        let f11 = StripKey.endGame(isActiveGame: sim.isGameActive, state: sim.isGameActive ? .normal : .dim)
        let f12 = StripKey(label: "F12", title: "HI-RES", status: isHiRes ? "ON" : "BBC", state: isHiRes ? .on : .normal)
        return [f1, f2, f3, f4, f5, f6, f7, f8, f9, f10, f11, f12]
    }

    func draw(
        into ctx: CGContext,
        viewSize: CGSize,
        worldImage: CGImage?,
        sim: Simulation,
        isHiRes: Bool,
        soundOn: Bool,
        musicOn: Bool,
        controller: BBCControllerSession,
        stripHover: Int?
    ) {
        let layout = FrameLayout.fit(viewSize)
        ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(origin: .zero, size: viewSize))

        // 1. 4:3 picture
        let pic = layout.picture
        if let img = worldImage {
            ctx.saveGState()
            ctx.interpolationQuality = isHiRes ? .high : .none
            ctx.draw(img, in: pic)
            ctx.restoreGState()
        }

        // 2. Hi-Res diegetic HUD overlay (when playing / paused / game over / initials).
        if isHiRes && (sim.mode == .playing || sim.mode == .paused || sim.mode == .gameOver || sim.mode == .enteringInitials) {
            drawHiResHUD(into: ctx, pic: pic, sim: sim)
        }

        // 3. Title / Info pages using shared BBCFrame PagePainter.
        let bright = fmodf(sim.time, 0.9) < 0.56
        switch sim.mode {
        case .title:
            let top3 = sim.highScores.prefix(3).map { TitlePage.Row($0.name, String(format: "%06d", $0.score)) }
            let prompt = controller.isJoystickActive ? "PRESS SPACE, F1 OR A TO PLAY" : "PRESS SPACE OR F1 TO PLAY"
            let page = TitlePage(
                title: "TANK BATTLE",
                titleRows: titleRows,
                credit: "BBC MICRO SPIRIT · MACOS METAL EDITION V1.0",
                tagline: "HOLD THE BASIN. OUTFLANK THE ARMOR.",
                prompt: prompt,
                rows: top3,
                numbered: true,
                hint: "F5 HIGH SCORES · F6 CONTROLS · F7 BRIEFING"
            )
            PagePainter.draw(in: ctx, picture: pic, flipped: false, hires: isHiRes) { p in
                p.draw(page, logo: isHiRes ? hiResLogo : nil, bright: bright, dim: isHiRes ? TitleBackdrop.fade * 0.72 : 0)
            }

        case .highScores:
            let rows = sim.highScores.enumerated().map { idx, entry -> TitlePage.Row in
                let label = entry.kills == 1 ? "KILL " : "KILLS"
                return TitlePage.Row("\(idx + 1). \(entry.name)", String(format: "%06d  (%2d %@)", entry.score, entry.kills, label))
            }
            let page = InfoPage("HIGH SCORES", sections: [.init("TOP COMMANDERS", rows: rows)], foot: "PRESS F11 OR ESC FOR TITLE")
            PagePainter.draw(in: ctx, picture: pic, flipped: false, hires: isHiRes) { p in p.draw(page) }

        case .controls:
            let statusLine = controller.statusText(showNoController: true)
            let sections: [InfoPage.Section] = [
                .init("MODERN DRIVE (F9)", rows: [
                    .init("KEYBOARD DRIVE / TURN", "W/S (OR UP/DN)  ·  A/D (OR L/R)"),
                    .init("CONTROLLER (LEFT STICK)", "UP/DN THROTTLE  ·  L/R TURN"),
                    .init("FIRE CANNON", "SPACE / RETURN  ·  A / R2 / R1"),
                ]),
                .init("CLASSIC DUAL-TREAD (F9)", rows: [
                    .init("KEYBOARD LEFT / RIGHT", "A/Z (LEFT)  ·  K/M (RIGHT)"),
                    .init("CONTROLLER TWIN STICKS", "L-STICK Y (LEFT) · R-STICK Y (RIGHT)"),
                    .init("REVERSE BOTH TRACKS", "L2 / LT (OR D-PAD)"),
                ]),
                .init("SYSTEM & DISPLAY", rows: [
                    .init("ACTIVE INPUT (F8)", statusLine),
                    .init("GRAPHICS & AUDIO (F12)", isHiRes ? "2027 HI-RES 3D PBR" : "1984 BBC MICRO"),
                    .init("PAUSE / END GAME", "F2 / F11"),
                ]),
            ]
            let page = InfoPage("CONTROLS", sections: sections, foot: "PRESS F11 OR ESC FOR TITLE")
            PagePainter.draw(in: ctx, picture: pic, flipped: false, hires: isHiRes) { p in p.draw(page) }

        case .briefing:
            let sections: [InfoPage.Section] = [
                .init("BATTLEFIELD TACTICS", text: [
                    "USE PYRAMIDS, BUNKERS AND MONOLITHS AS COVER.",
                    "ENEMIES FLASH & CHIRP BEFORE FIRING — PIVOT OR REVERSE.",
                    "ONLY ONE LIVE PLAYER SHELL AT A TIME — MAKE IT COUNT.",
                    "EXTRA TANK AWARDED EVERY 15,000 POINTS (MAX 5).",
                ]),
                .init("TARGETS", rows: [
                    .init("ENEMY TANK", "1,000 PTS"),
                    .init("GUIDED MISSILE (SHOOT OR LEAD INTO COVER)", "2,000 PTS"),
                    .init("SUPERTANK", "3,000 PTS"),
                    .init("BONUS FLYING SAUCER", "5,000 PTS"),
                ]),
                .init("DISPLAY & AUDIO", text: [
                    "F12: 1984 BBC WIREFRAME / 2027 3D PBR.",
                    "F9: MODERN STEERING / CLASSIC DUAL-TREAD.",
                    "100% SCRATCH-SYNTHESISED — ZERO RECORDED SAMPLES.",
                ]),
            ]
            let page = InfoPage("BRIEFING", sections: sections, foot: "PRESS F11 OR ESC FOR TITLE")
            PagePainter.draw(in: ctx, picture: pic, flipped: false, hires: isHiRes) { p in p.draw(page) }

        case .paused:
            if controller.pauseBanner != .none {
                let banner = controller.pauseBanner == .disconnected ? "CONTROLLER DISCONNECTED" : "CONTROLLER RECONNECTED"
                PagePainter.draw(in: ctx, picture: pic, flipped: false, hires: isHiRes) { p in
                    p.backed(banner, y: 215, size: 16, color: p.yellow)
                    p.backed(controller.statusText(showNoController: true), y: 185, size: 14, color: p.white)
                }
            }
        default:
            break
        }

        // 4. Low-battery non-blocking banner (below top score line).
        if controller.showLowBatteryBanner {
            let pct = controller.lowBatteryToastPercent
            PagePainter.draw(in: ctx, picture: pic, flipped: false, hires: isHiRes) { p in
                BBCOverlay.drawLowBatteryBanner(percent: pct, time: Double(sim.time), picW: 1024, y: 690, into: &p)
            }
        }

        // 5. Standard red BBC 12-key strip.
        let keys = buildStripKeys(sim: sim, isHiRes: isHiRes, soundOn: soundOn, musicOn: musicOn, controller: controller)
        if let stripImg = stripPicture.image(StripLook(keys: keys, hover: stripHover), width: Int(layout.strip.width.rounded())) {
            ctx.draw(stripImg, in: layout.strip)
        }
    }

    private func drawHiResHUD(into ctx: CGContext, pic: CGRect, sim: Simulation) {
        let sx = pic.width / 1024.0
        let sy = pic.height / 768.0
        ctx.saveGState()
        ctx.translateBy(x: pic.minX, y: pic.minY)
        ctx.scaleBy(x: sx, y: sy)

        // Subtle armored viewport edge vignette.
        ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.24))
        ctx.fill(CGRect(x: 0, y: 0, width: 1024, height: 18))
        ctx.fill(CGRect(x: 0, y: 750, width: 1024, height: 18))

        // Hit flash red border tint.
        if sim.player.hitFlash > 0.08 {
            ctx.setStrokeColor(CGColor(srgbRed: 1, green: 0.16, blue: 0.08, alpha: CGFloat(sim.player.hitFlash * 0.72)))
            ctx.setLineWidth(18)
            ctx.stroke(CGRect(x: 9, y: 9, width: 1006, height: 750))
        }

        // Subtle etched glass reticle at center.
        let cx: CGFloat = 512, cy: CGFloat = 396
        let locked = sim.enemies.contains { e in
            guard e.alive else { return false }
            let dx = e.x - sim.player.x, dz = e.z - sim.player.z
            return hypotf(dx, dz) < 140 && abs(WorldMap.wrapAngle(atan2f(dx, dz) - sim.player.heading)) < 0.045
                && !sim.world.isBlocked(ax: sim.player.x, az: sim.player.z, bx: e.x, bz: e.z)
        }
        let retCol = locked
            ? CGColor(srgbRed: 1.0, green: 0.30, blue: 0.16, alpha: 0.92)
            : CGColor(srgbRed: 0.98, green: 0.85, blue: 0.52, alpha: 0.65)
        ctx.setStrokeColor(retCol)
        ctx.setLineWidth(2.0)
        ctx.move(to: CGPoint(x: cx - 34, y: cy)); ctx.addLine(to: CGPoint(x: cx - 12, y: cy))
        ctx.move(to: CGPoint(x: cx + 12, y: cy)); ctx.addLine(to: CGPoint(x: cx + 34, y: cy))
        ctx.move(to: CGPoint(x: cx, y: cy - 26)); ctx.addLine(to: CGPoint(x: cx, y: cy - 10))
        ctx.move(to: CGPoint(x: cx, y: cy + 10)); ctx.addLine(to: CGPoint(x: cx, y: cy + 26))
        ctx.strokePath()
        if locked {
            ctx.setLineWidth(2.2)
            ctx.stroke(CGRect(x: cx - 20, y: cy - 20, width: 40, height: 40))
        }

        // Elite-inspired tilted holographic tactical radar scanner plate with 3D rim thickness.
        let rx: CGFloat = 512, ry: CGFloat = 684
        let radX: CGFloat = 116, radY: CGFloat = 45
        let thickness: CGFloat = 11

        // Soft cast drop shadow beneath the solid console plate.
        ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.34))
        ctx.fillEllipse(in: CGRect(x: rx - radX - 8, y: ry - radY - thickness - 7, width: (radX + 8) * 2, height: (radY + 5) * 2))

        // Extruded 3D metallic skirt (side wall of the radar plate).
        let outerW = (radX + 6) * 2, outerH = (radY + 4.5) * 2
        ctx.saveGState()
        let wallPath = CGMutablePath()
        wallPath.addEllipse(in: CGRect(x: rx - radX - 6, y: ry - radY - thickness - 4.5, width: outerW, height: outerH))
        wallPath.addRect(CGRect(x: rx - radX - 6, y: ry - thickness, width: outerW, height: thickness))
        ctx.addPath(wallPath)
        ctx.clip()
        if let grad = CGGradient(
            colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
            colors: [
                CGColor(srgbRed: 0.14, green: 0.11, blue: 0.10, alpha: 0.96),
                CGColor(srgbRed: 0.36, green: 0.25, blue: 0.18, alpha: 0.96),
                CGColor(srgbRed: 0.20, green: 0.15, blue: 0.13, alpha: 0.96),
                CGColor(srgbRed: 0.09, green: 0.07, blue: 0.07, alpha: 0.96),
            ] as CFArray,
            locations: [0.0, 0.32, 0.68, 1.0]
        ) {
            ctx.drawLinearGradient(grad, start: CGPoint(x: rx - radX - 6, y: ry), end: CGPoint(x: rx + radX + 6, y: ry), options: [])
        }
        ctx.restoreGState()
        // Lower lip highlight line
        ctx.setStrokeColor(CGColor(srgbRed: 0.56, green: 0.36, blue: 0.20, alpha: 0.55))
        ctx.setLineWidth(1.2)
        ctx.saveGState()
        ctx.translateBy(x: rx, y: ry - thickness)
        ctx.scaleBy(x: radX + 5.5, y: radY + 4.0)
        ctx.addArc(center: .zero, radius: 1.0, startAngle: .pi * 1.02, endAngle: .pi * 1.98, clockwise: false)
        ctx.restoreGState()
        ctx.strokePath()

        // Top beveled bezel rim & dark scanner glass surface
        ctx.setFillColor(CGColor(srgbRed: 0.18, green: 0.13, blue: 0.11, alpha: 0.92))
        ctx.fillEllipse(in: CGRect(x: rx - radX - 6, y: ry - radY - 4.5, width: outerW, height: outerH))
        ctx.setFillColor(CGColor(srgbRed: 0.03, green: 0.05, blue: 0.07, alpha: 0.86))
        ctx.fillEllipse(in: CGRect(x: rx - radX, y: ry - radY, width: radX * 2, height: radY * 2))
        ctx.setStrokeColor(CGColor(srgbRed: 0.98, green: 0.60, blue: 0.24, alpha: 0.88))
        ctx.setLineWidth(2.2)
        ctx.strokeEllipse(in: CGRect(x: rx - radX, y: ry - radY, width: radX * 2, height: radY * 2))

        // Concentric perspective range rings
        ctx.setStrokeColor(CGColor(srgbRed: 0.98, green: 0.58, blue: 0.22, alpha: 0.24))
        ctx.setLineWidth(1.0)
        for frac: CGFloat in [0.35, 0.68] {
            ctx.strokeEllipse(in: CGRect(x: rx - radX * frac, y: ry - radY * frac, width: radX * 2 * frac, height: radY * 2 * frac))
        }
        // Perspective cardinal axes
        ctx.move(to: CGPoint(x: rx - radX, y: ry)); ctx.addLine(to: CGPoint(x: rx + radX, y: ry))
        ctx.move(to: CGPoint(x: rx, y: ry - radY)); ctx.addLine(to: CGPoint(x: rx, y: ry + radY))
        ctx.strokePath()

        // Subtle ground cover markers (pyramids, bunkers, monoliths) on the scanner plane.
        for obs in sim.world.obstacles {
            let dx = obs.x - sim.player.x, dz = obs.z - sim.player.z
            let oxN = (dx * sim.player.rightX + dz * sim.player.rightZ) / Simulation.radarRange
            let ozN = (dx * sim.player.forwardX + dz * sim.player.forwardZ) / Simulation.radarRange
            let d = hypotf(oxN, ozN)
            guard d < 0.88 else { continue }
            let ox = rx + CGFloat(oxN) * (radX - 8)
            let oy = ry + CGFloat(ozN) * (radY - 5)
            ctx.setFillColor(CGColor(srgbRed: 0.62, green: 0.58, blue: 0.52, alpha: 0.28))
            switch obs.kind {
            case .pyramid:
                ctx.move(to: CGPoint(x: ox, y: oy + 3.2))
                ctx.addLine(to: CGPoint(x: ox - 3.6, y: oy - 2.0))
                ctx.addLine(to: CGPoint(x: ox + 3.6, y: oy - 2.0))
                ctx.closePath()
                ctx.fillPath()
            case .cube:
                ctx.fill(CGRect(x: ox - 3.2, y: oy - 2.2, width: 6.4, height: 4.4))
            case .monolith:
                ctx.fill(CGRect(x: ox - 3.8, y: oy - 1.8, width: 7.6, height: 3.6))
            }
        }

        // Forward FOV cone
        ctx.setFillColor(CGColor(srgbRed: 1.0, green: 0.66, blue: 0.26, alpha: 0.10))
        ctx.move(to: CGPoint(x: rx, y: ry))
        ctx.addLine(to: CGPoint(x: rx - radX * 0.52, y: ry + radY * 0.85))
        ctx.addLine(to: CGPoint(x: rx + radX * 0.52, y: ry + radY * 0.85))
        ctx.closePath()
        ctx.fillPath()
        ctx.setStrokeColor(CGColor(srgbRed: 1.0, green: 0.66, blue: 0.26, alpha: 0.42))
        ctx.setLineWidth(1.2)
        ctx.move(to: CGPoint(x: rx, y: ry)); ctx.addLine(to: CGPoint(x: rx - radX * 0.52, y: ry + radY * 0.85))
        ctx.move(to: CGPoint(x: rx, y: ry)); ctx.addLine(to: CGPoint(x: rx + radX * 0.52, y: ry + radY * 0.85))
        ctx.strokePath()

        // Outer compass tick marks
        ctx.setStrokeColor(CGColor(srgbRed: 0.98, green: 0.62, blue: 0.28, alpha: 0.55))
        for k in 0..<12 {
            let a = CGFloat(k) * CGFloat.pi * 2 / 12
            ctx.move(to: CGPoint(x: rx + sin(a) * radX * 0.92, y: ry + cos(a) * radY * 0.92))
            ctx.addLine(to: CGPoint(x: rx + sin(a) * radX, y: ry + cos(a) * radY))
        }
        ctx.strokePath()

        // Sweeping scanner trail wedge + bright leading arm
        let sweepA = CGFloat(sim.radarAngle)
        ctx.setFillColor(CGColor(srgbRed: 1.0, green: 0.72, blue: 0.28, alpha: 0.15))
        ctx.move(to: CGPoint(x: rx, y: ry))
        for step in 0...6 {
            let a = sweepA - CGFloat(step) * 0.08
            ctx.addLine(to: CGPoint(x: rx + sin(a) * (radX - 3), y: ry + cos(a) * (radY - 2)))
        }
        ctx.closePath()
        ctx.fillPath()
        ctx.setStrokeColor(CGColor(srgbRed: 1.0, green: 0.78, blue: 0.38, alpha: 0.92))
        ctx.setLineWidth(1.8)
        ctx.move(to: CGPoint(x: rx, y: ry))
        ctx.addLine(to: CGPoint(x: rx + sin(sweepA) * (radX - 3), y: ry + cos(sweepA) * (radY - 2)))
        ctx.strokePath()

        // Player center chevron
        ctx.setFillColor(CGColor(srgbRed: 0.98, green: 0.95, blue: 0.85, alpha: 0.95))
        ctx.move(to: CGPoint(x: rx, y: ry + 6))
        ctx.addLine(to: CGPoint(x: rx - 4, y: ry - 3))
        ctx.addLine(to: CGPoint(x: rx + 4, y: ry - 3))
        ctx.closePath()
        ctx.fillPath()

        // Clean flat blips directly on the scanner plane (distinct shapes & colours, no stalks).
        for e in sim.enemies where e.alive {
            let dx = e.x - sim.player.x, dz = e.z - sim.player.z
            let bxN = (dx * sim.player.rightX + dz * sim.player.rightZ) / Simulation.radarRange
            let bzN = (dx * sim.player.forwardX + dz * sim.player.forwardZ) / Simulation.radarRange
            let d = hypotf(bxN, bzN)
            let sc: Float = d > 0.9 ? 0.9 / d : 1.0
            let bx = rx + CGFloat(bxN * sc) * (radX - 10)
            let by = ry + CGFloat(bzN * sc) * (radY - 6)
            let bCol: CGColor
            switch e.kind {
            case .supertank: bCol = CGColor(srgbRed: 1.0, green: 0.25, blue: 0.14, alpha: 1)
            case .missile:   bCol = CGColor(srgbRed: 1.0, green: 0.48, blue: 0.08, alpha: 1)
            case .saucer:    bCol = CGColor(srgbRed: 0.45, green: 0.92, blue: 1.0, alpha: 1)
            case .tank:      bCol = CGColor(srgbRed: 1.0, green: 0.78, blue: 0.22, alpha: 1)
            }
            ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.65))
            ctx.fill(CGRect(x: bx - 5.5, y: by - 4.5, width: 11, height: 9))
            ctx.setFillColor(bCol)
            switch e.kind {
            case .saucer:
                ctx.fillEllipse(in: CGRect(x: bx - 6.5, y: by - 3.2, width: 13, height: 6.4))
            case .missile:
                ctx.move(to: CGPoint(x: bx, y: by + 5))
                ctx.addLine(to: CGPoint(x: bx - 5, y: by))
                ctx.addLine(to: CGPoint(x: bx, y: by - 5))
                ctx.addLine(to: CGPoint(x: bx + 5, y: by))
                ctx.closePath()
                ctx.fillPath()
            default:
                ctx.fill(CGRect(x: bx - 4.5, y: by - 3.5, width: 9, height: 7))
            }
        }

        // Clean top corners: SCORE / HIGH on subtle translucent pills for crisp legibility over bright sky.
        func text(_ s: String, x: CGFloat, y: CGFloat, size: CGFloat, color: CGColor, alignRight: Bool = false, center: Bool = false) {
            let font = CTFontCreateWithName("AvenirNextCondensed-Bold" as CFString, size, nil)
            let attr = [kCTFontAttributeName: font, kCTForegroundColorAttributeName: color] as CFDictionary
            let line = CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, s as CFString, attr)!)
            let w = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
            ctx.textPosition = CGPoint(x: alignRight ? x - w : (center ? x - w * 0.5 : x), y: y)
            CTLineDraw(line, ctx)
        }
        ctx.setFillColor(CGColor(srgbRed: 0.03, green: 0.04, blue: 0.06, alpha: 0.52))
        ctx.fill(CGRect(x: 20, y: 672, width: 158, height: 68))
        ctx.fill(CGRect(x: 846, y: 672, width: 158, height: 68))
        let cream = CGColor(srgbRed: 0.98, green: 0.93, blue: 0.82, alpha: 0.98)
        let amber = CGColor(srgbRed: 1.0, green: 0.65, blue: 0.22, alpha: 0.98)
        text("SCORE", x: 34, y: 716, size: 15, color: amber)
        text(String(format: "%06d", sim.score), x: 34, y: 682, size: 32, color: cream)
        text("HIGH", x: 990, y: 716, size: 15, color: amber, alignRight: true)
        text(String(format: "%06d", sim.highScore), x: 990, y: 682, size: 32, color: cream, alignRight: true)

        // Detailed armored tank silhouettes for spare lives (bottom left, inside subtle backing pill).
        if sim.lives > 0 {
            let pillW = CGFloat(sim.lives * 56 + 18)
            ctx.setFillColor(CGColor(srgbRed: 0.03, green: 0.04, blue: 0.06, alpha: 0.56))
            ctx.fill(CGRect(x: 20, y: 18, width: pillW, height: 40))
            for i in 0..<sim.lives {
                drawHiResTankIcon(into: ctx, x: CGFloat(32 + i * 56), y: 24)
            }
        }

        if sim.statusMessageTimer > 0 && !sim.statusMessage.isEmpty && sim.mode == .playing {
            ctx.setFillColor(CGColor(srgbRed: 0.03, green: 0.04, blue: 0.06, alpha: 0.56))
            ctx.fill(CGRect(x: 382, y: 580, width: 260, height: 32))
            text(sim.statusMessage, x: 512, y: 588, size: 22, color: amber, center: true)
        }

        if let threat = sim.incomingThreatBearing, sim.mode == .playing, fmodf(sim.time * 8.0, 1.0) < 0.65 {
            let warn = threat < -0.25 ? "<<<  INCOMING" : (threat > 0.25 ? "INCOMING  >>>" : "INCOMING")
            let warnCol = CGColor(srgbRed: 1.0, green: 0.24, blue: 0.14, alpha: 0.96)
            ctx.setFillColor(CGColor(srgbRed: 0.14, green: 0.02, blue: 0.02, alpha: 0.65))
            ctx.fill(CGRect(x: 412, y: 540, width: 200, height: 32))
            text(warn, x: 512, y: 548, size: 20, color: warnCol, center: true)
        }

        if sim.mode == .paused {
            ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.55))
            ctx.fill(CGRect(x: 342, y: 356, width: 340, height: 82))
            text("PAUSED", x: 512, y: 378, size: 46, color: cream, center: true)
        } else if sim.mode == .enteringInitials {
            ctx.setFillColor(CGColor(srgbRed: 0.02, green: 0.03, blue: 0.05, alpha: 0.84))
            ctx.fill(CGRect(x: 252, y: 292, width: 520, height: 196))
            text("NEW HIGH SCORE!", x: 512, y: 440, size: 32, color: amber, center: true)
            let disp = sim.pendingInitials.padding(toLength: 4, withPad: "_", startingAt: 0)
            text(disp, x: 512, y: 368, size: 54, color: cream, center: true)
            text("TYPE INITIALS AND PRESS RETURN", x: 512, y: 320, size: 17, color: cream, center: true)
        } else if sim.mode == .gameOver {
            ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.68))
            ctx.fill(CGRect(x: 262, y: 326, width: 500, height: 132))
            text("GAME OVER", x: 512, y: 392, size: 48, color: CGColor(srgbRed: 1, green: 0.35, blue: 0.2, alpha: 1), center: true)
            text("PRESS SPACE OR F1 TO PLAY AGAIN", x: 512, y: 350, size: 18, color: cream, center: true)
        }

        ctx.restoreGState()
    }

    private func drawHiResTankIcon(into ctx: CGContext, x: CGFloat, y: CGFloat) {
        let trackDark = CGColor(srgbRed: 0.14, green: 0.14, blue: 0.13, alpha: 1)
        let wheelCol = CGColor(srgbRed: 0.34, green: 0.35, blue: 0.30, alpha: 1)
        let hullMid = CGColor(srgbRed: 0.96, green: 0.62, blue: 0.22, alpha: 1)
        let hullTop = CGColor(srgbRed: 1.00, green: 0.84, blue: 0.46, alpha: 1)
        let barrelCol = CGColor(srgbRed: 0.86, green: 0.50, blue: 0.16, alpha: 1)

        // Track belt silhouette
        ctx.setFillColor(trackDark)
        ctx.addPath(CGPath(roundedRect: CGRect(x: x, y: y, width: 38, height: 10), cornerWidth: 4.5, cornerHeight: 4.5, transform: nil))
        ctx.fillPath()
        // Five roadwheels
        ctx.setFillColor(wheelCol)
        for w in 0..<5 {
            ctx.fillEllipse(in: CGRect(x: x + 3.5 + CGFloat(w) * 6.8, y: y + 2.0, width: 5.0, height: 5.0))
        }
        // Sloped hull body + side skirt line
        ctx.setFillColor(hullMid)
        ctx.move(to: CGPoint(x: x + 1, y: y + 9))
        ctx.addLine(to: CGPoint(x: x + 37, y: y + 9))
        ctx.addLine(to: CGPoint(x: x + 39, y: y + 12))
        ctx.addLine(to: CGPoint(x: x + 30, y: y + 15))
        ctx.addLine(to: CGPoint(x: x + 4, y: y + 15))
        ctx.addLine(to: CGPoint(x: x + 2, y: y + 12))
        ctx.closePath()
        ctx.fillPath()
        // Turret + cupola
        ctx.setFillColor(hullTop)
        ctx.move(to: CGPoint(x: x + 10, y: y + 15))
        ctx.addLine(to: CGPoint(x: x + 27, y: y + 15))
        ctx.addLine(to: CGPoint(x: x + 24, y: y + 21))
        ctx.addLine(to: CGPoint(x: x + 12, y: y + 21))
        ctx.closePath()
        ctx.fillPath()
        ctx.fill(CGRect(x: x + 13, y: y + 21, width: 6, height: 2.5))
        // Antenna
        ctx.setStrokeColor(hullTop)
        ctx.setLineWidth(1.2)
        ctx.move(to: CGPoint(x: x + 12.5, y: y + 21))
        ctx.addLine(to: CGPoint(x: x + 11.5, y: y + 27.5))
        ctx.strokePath()
        // Main barrel + bore evacuator + muzzle brake
        ctx.setFillColor(barrelCol)
        ctx.fill(CGRect(x: x + 25, y: y + 17.5, width: 19, height: 2.6))
        ctx.setFillColor(hullTop)
        ctx.fill(CGRect(x: x + 31, y: y + 16.8, width: 4.5, height: 4.0))
        ctx.fill(CGRect(x: x + 42.5, y: y + 16.6, width: 3.0, height: 4.4))
    }
}
