import AppKit
import BBCAppShell
import BBCController
import BBCFrame
import BBCHighScores
import Foundation
import TankBattleCore

extension HighScoreEntry: BBCHighScoreRecord {}

final class GameView: NSView {
    let sim = Simulation()
    let bbc = BBCRenderer()
    let hud = HUDOverlay()
    let input = InputManager()
    let audio = AudioOutput()
    let renderer: MetalRenderer?
    let scoreStore: BBCHighScoreStore<HighScoreEntry>

    var isHiRes: Bool {
        didSet { UserDefaults.standard.set(isHiRes, forKey: "tankBattle.isHiRes") }
    }
    var soundOn = true
    var musicOn = true
    var stripHover: Int?

    private var timer: Timer?
    private var lastTick: TimeInterval = ProcessInfo.processInfo.systemUptime
    private var accumulator: Float = 0

    override var acceptsFirstResponder: Bool { true }

    override init(frame frameRect: NSRect) {
        // First launch defaults to Classic 1984 BBC Micro; thereafter persisted.
        if UserDefaults.standard.object(forKey: "tankBattle.isHiRes") == nil {
            self.isHiRes = false
        } else {
            self.isHiRes = UserDefaults.standard.bool(forKey: "tankBattle.isHiRes")
        }
        let seed = [
            HighScoreEntry(name: "BBC", score: 5000, kills: 5),
            HighScoreEntry(name: "ACE", score: 3000, kills: 3),
            HighScoreEntry(name: "TANK", score: 1000, kills: 1),
        ]
        self.scoreStore = BBCHighScoreStore<HighScoreEntry>(
            fileURL: BBCHighScoreStore<HighScoreEntry>.defaultURL(appFolder: "TankBattle", filename: "highscores.json"),
            maxEntries: 5,
            defaultHighest: 5000,
            seed: seed,
            prettyPrint: true
        )
        self.sim.highScores = scoreStore.entries
        self.sim.highScore = scoreStore.highest
        self.renderer = MetalRenderer(world: sim.world)
        super.init(frame: frameRect)
        wantsLayer = true
        self.sim.onHighScoresChanged = { [weak self] _ in
            guard let self else { return }
            if let newest = self.sim.highScores.first(where: { $0.score == self.sim.score }) {
                self.scoreStore.insert(newest)
            }
            self.sim.highScores = self.scoreStore.entries
            self.sim.highScore = self.scoreStore.highest
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    func startLoop() {
        audio.start()
        lastTick = ProcessInfo.processInfo.systemUptime
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            self?.tick()
        }
    }

    func stopLoop() {
        timer?.invalidate()
        timer = nil
        audio.stop()
    }

    private func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        let dt = Float(min(max(now - lastTick, 0), 0.05))
        lastTick = now

        // Controller disconnect auto-pause / reconnect / 90 s low-battery reminder.
        let tickRes = input.session.tick(
            dt: Double(dt),
            isPlaying: sim.mode == .playing,
            isPaused: sim.mode == .paused,
            allowBatteryPopup: true
        )
        if tickRes.shouldAutoPause {
            sim.mode = .paused
        }

        // Controller menu/start edges.
        if input.monitor.consumePauseEdge() && sim.isGameActive {
            pressKey(2)
        }
        if (sim.mode == .title || sim.mode == .gameOver) && input.monitor.consumeStartEdge() {
            startGame()
        }
        if (sim.mode == .highScores || sim.mode == .controls || sim.mode == .briefing) && input.monitor.consumeBackEdge() {
            pressKey(11)
        }

        accumulator += dt
        let pInput = (sim.mode == .playing) ? input.samplePlayerInput() : PlayerInput()
        while accumulator >= Simulation.fixedDT {
            sim.step(dt: Simulation.fixedDT, input: pInput)
            accumulator -= Simulation.fixedDT
        }

        // Drain audio events and trigger tactile DualSense/Xbox haptics.
        let events = sim.drainSounds()
        for ev in events {
            switch ev {
            case .playerCannon:
                input.monitor.playKick(intensity: 0.68, sharpness: 0.78)
            case .playerHit:
                input.monitor.playRumble(impactIntensity: 0.95, impactSharpness: 0.52, continuousIntensity: 0.70, continuousSharpness: 0.30, duration: 0.48, decayTail: true)
            case .enemyTelegraph:
                input.monitor.playKick(intensity: 0.22, sharpness: 0.90)
            case .extraLife:
                input.monitor.playRumble(impactIntensity: 0.45, impactSharpness: 0.75, continuousIntensity: 0.28, continuousSharpness: 0.55, duration: 0.32, decayTail: true)
            case .explosion(_, let dist, let big) where big && dist < 95:
                let k = max(0.18, 1.0 - dist / 95.0)
                input.monitor.playRumble(impactIntensity: k * 0.55, impactSharpness: 0.42, continuousIntensity: k * 0.35, continuousSharpness: 0.25, duration: 0.28, decayTail: true)
            default:
                break
            }
        }

        // Gather spatialized continuous emitters (Doppler missile, saucer shimmer, supertank rumble).
        var emitters = AudioEmitterState()
        for e in sim.enemies where e.alive {
            let (pan, dist) = sim.spatial(x: e.x, z: e.z)
            switch e.kind {
            case .missile:
                emitters.missileActive = true
                emitters.missilePan = pan
                emitters.missileDistance = dist
                let dx = sim.player.x - e.x, dz = sim.player.z - e.z
                let approach = (dx * sinf(e.heading) + dz * cosf(e.heading)) / max(dist, 0.1)
                emitters.missileApproach = approach
            case .saucer:
                emitters.saucerActive = true
                emitters.saucerPan = pan
                emitters.saucerDistance = dist
            case .supertank:
                if !emitters.supertankActive || dist < emitters.supertankDistance {
                    emitters.supertankActive = true
                    emitters.supertankPan = pan
                    emitters.supertankDistance = dist
                }
            case .tank:
                break
            }
        }

        audio.sync(
            events: events,
            isHiRes: isHiRes,
            soundEnabled: soundOn,
            musicEnabled: musicOn,
            throttle: min(1, abs(sim.player.speed) / Simulation.maxPlayerSpeed),
            turn: min(1, abs(sim.player.turnRate) / Simulation.maxTurnRate),
            isPlaying: sim.mode == .playing,
            emitters: emitters
        )
        input.updateLightBar(sim: sim)
        needsDisplay = true
    }

    func startGame() {
        input.session.clearPauseBanner()
        input.dropStartKeys()
        sim.startNewGame()
    }

    func pressKey(_ fNumber: Int) {
        switch fNumber {
        case 1:
            if sim.mode == .paused {
                input.session.clearPauseBanner()
                sim.mode = .playing
            } else if sim.mode != .playing {
                startGame()
            }
        case 2:
            if sim.isGameActive {
                input.session.clearPauseBanner()
                sim.togglePause()
            }
        case 3:
            soundOn.toggle()
        case 4:
            musicOn.toggle()
        case 5:
            if !sim.isGameActive { sim.mode = (sim.mode == .highScores) ? .title : .highScores }
        case 6:
            if !sim.isGameActive { sim.mode = (sim.mode == .controls) ? .title : .controls }
        case 7:
            if !sim.isGameActive { sim.mode = (sim.mode == .briefing) ? .title : .briefing }
        case 8:
            input.session.cycleMode()
        case 9:
            sim.driveMode = sim.driveMode.toggled
        case 10:
            window?.toggleFullScreen(nil)
        case 11:
            input.session.clearPauseBanner()
            sim.endToTitle()
        case 12:
            isHiRes.toggle()
        default:
            break
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let layout = FrameLayout.fit(bounds.size)
        let pixW = min(1024, max(512, Int(layout.picture.width.rounded())))
        let pixH = max(384, Int((Double(pixW) * 0.75).rounded()))
        let blur = isHiRes && sim.mode == .title
        let worldImg = renderer?.renderPicture(
            sim: sim, bbcRenderer: bbc, isHiRes: isHiRes,
            width: pixW, height: pixH, blurForTitle: blur
        )
        hud.draw(
            into: ctx,
            viewSize: bounds.size,
            worldImage: worldImg,
            sim: sim,
            isHiRes: isHiRes,
            soundOn: soundOn,
            musicOn: musicOn,
            controller: input.session,
            stripHover: stripHover
        )
    }

    override func keyDown(with event: NSEvent) {
        let code = event.keyCode
        // Allow typing initials cleanly on new high score (including Backspace repeat).
        if sim.mode == .enteringInitials {
            if code == InputManager.keyReturn || code == 76 {
                sim.submitInitials(sim.pendingInitials)
                needsDisplay = true
                return
            }
            if code == 51 { // Backspace
                if !sim.pendingInitials.isEmpty { sim.pendingInitials.removeLast() }
                needsDisplay = true
                return
            }
            if let chars = event.charactersIgnoringModifiers?.uppercased() {
                for ch in chars where (ch.isLetter || ch.isNumber) && sim.pendingInitials.count < 4 {
                    sim.pendingInitials.append(ch)
                }
            }
            needsDisplay = true
            return
        }

        if event.isARepeat { return }
        // Escape returns to title from info pages, or pauses in game.
        if code == 53 {
            if sim.mode == .highScores || sim.mode == .controls || sim.mode == .briefing {
                pressKey(11)
            } else if sim.isGameActive {
                pressKey(2)
            }
            return
        }
        // Function keys F1–F12
        if let fNum = KeyStrip.fKeyCodes[code] {
            pressKey(fNum)
            return
        }
        // Start on Space/Return when on title or game over (and drop held start keys!).
        if (sim.mode == .title || sim.mode == .gameOver) && (code == InputManager.keySpace || code == InputManager.keyReturn) {
            input.keyDown(event)
            startGame()
            return
        }
        input.keyDown(event)
    }

    override func keyUp(with event: NSEvent) {
        input.keyUp(event)
    }

    override func mouseMoved(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let layout = FrameLayout.fit(bounds.size)
        let newHover = KeyStrip.hit(layout.strip, p) // 0-based for hover
        if newHover != stripHover {
            stripHover = newHover
            needsDisplay = true
        }
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let layout = FrameLayout.fit(bounds.size)
        if let fNum = KeyStrip.fKeyNumber(at: p, in: layout.strip) { // 1-based for pressKey
            pressKey(fNum)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    var window: NSWindow?
    var gameView: GameView?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let view = GameView(frame: NSRect(x: 0, y: 0, width: 1024, height: 832))
        let win = BBCAppShell.makeWindow(BBCWindowConfig(title: "Tank Battle"), delegate: self)
        win.contentView = view
        win.makeFirstResponder(view)
        win.makeKeyAndOrderFront(nil)

        BBCAppShell.installStandardMenu(BBCMenuConfig(
            appName: "Tank Battle",
            onPauseResume: { [weak view] in view?.pressKey(2) },
            onEndGame: { [weak view] in view?.pressKey(11) },
            extraGameItems: [
                BBCMenuItemSpec(title: "Toggle Drive Mode: Modern / Classic (F9)") { [weak view] in view?.pressKey(9) },
            ],
            onToggleDisplayMode: { [weak view] in view?.pressKey(12) },
            onToggleFullScreen: { [weak win] in win?.toggleFullScreen(nil) }
        ))

        self.window = win
        self.gameView = view
        NSApp.activate(ignoringOtherApps: true)
        view.startLoop()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        gameView?.stopLoop()
    }
}

// CLI handling: --check, --icon <path>, --snapshot <dir>
let args = CommandLine.arguments
if args.contains("--check") {
    let sim = Simulation()
    sim.startNewGame()
    sim.step(dt: Simulation.fixedDT, input: PlayerInput())
    if MetalRenderer(world: sim.world) == nil {
        fputs("TankBattle check warning: Metal unavailable\n", stderr)
    }
    print("TankBattle v1.0.1 OK")
    exit(0)
}

if BBCAppShell.handleStandardCLI(
    arguments: args,
    onIcon: { url in
        do {
            try Snapshot.exportIcon(to: url.path)
            print("Wrote icon to \(url.path)")
            exit(0)
        } catch {
            fputs("Icon export failed: \(error)\n", stderr)
            exit(1)
        }
    },
    onSnapshot: { url in
        do {
            try Snapshot.exportAll(to: url)
            print("Wrote snapshots to \(url.path)")
            exit(0)
        } catch {
            fputs("Snapshot export failed: \(error)\n", stderr)
            exit(1)
        }
    }
) {
    exit(0)
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
