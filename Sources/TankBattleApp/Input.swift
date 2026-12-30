import AppKit
import BBCController
import Foundation
import TankBattleCore

/// Manages keyboard state (with `dropStartKeys()` safety) and `BBCControllerSession`.
final class InputManager {
    let monitor = BBCControllerMonitor(startDiscovery: true)
    let session: BBCControllerSession

    private var pressed: Set<UInt16> = []
    private var ignoredUntilRelease: Set<UInt16> = []
    private var ignorePadAUntilRelease = false
    private var fireQueued = false
    private var keySteerHoldTime: Float = 0
    private var lastSampleTime: TimeInterval = ProcessInfo.processInfo.systemUptime

    // Key codes (macOS ANSI)
    static let keyW: UInt16 = 13
    static let keyA: UInt16 = 0
    static let keyS: UInt16 = 1
    static let keyD: UInt16 = 2
    static let keyZ: UInt16 = 6
    static let keyK: UInt16 = 40
    static let keyM: UInt16 = 46
    static let keySpace: UInt16 = 49
    static let keyReturn: UInt16 = 36
    static let keyLeft: UInt16 = 123
    static let keyRight: UInt16 = 124
    static let keyDown: UInt16 = 125
    static let keyUp: UInt16 = 126

    init() {
        self.session = BBCControllerSession(
            monitor: monitor,
            allowedModes: [.keys, .joystick],
            defaults: .standard,
            defaultsKey: "tankBattle.controlMode"
        )
    }

    func keyDown(_ event: NSEvent) {
        if event.isARepeat { return }
        let code = event.keyCode
        pressed.insert(code)
        if (code == Self.keySpace || code == Self.keyReturn) && !ignoredUntilRelease.contains(code) {
            fireQueued = true
        }
    }

    func keyUp(_ event: NSEvent) {
        let code = event.keyCode
        pressed.remove(code)
        ignoredUntilRelease.remove(code)
    }

    func clearAll() {
        pressed.removeAll()
        ignoredUntilRelease.removeAll()
        fireQueued = false
    }

    /// Call on every `startNewGame()` so holding Space/Return/A on the title page never fires on frame 1.
    func dropStartKeys() {
        ignoredUntilRelease.insert(Self.keySpace)
        ignoredUntilRelease.insert(Self.keyReturn)
        if monitor.extendedGamepad?.buttonA.isPressed == true {
            ignorePadAUntilRelease = true
        }
        fireQueued = false
        monitor.syncStandardEdges()
    }

    private func isDown(_ code: UInt16) -> Bool {
        pressed.contains(code) && !ignoredUntilRelease.contains(code)
    }

    /// Exponential / logarithmic precision curve for smooth fine aiming at small inputs
    /// while preserving full turning authority at 100% deflection.
    static func precisionCurve(_ value: Float, deadzone: Float = 0.08, exponent: Float = 2.4) -> Float {
        let mag = abs(value)
        guard mag > deadzone else { return 0 }
        let norm = min(1.0, (mag - deadzone) / (1.0 - deadzone))
        return (value >= 0 ? 1.0 : -1.0) * powf(norm, exponent)
    }

    func samplePlayerInput() -> PlayerInput {
        let now = ProcessInfo.processInfo.systemUptime
        let dt = Float(min(max(now - lastSampleTime, 0), 0.05))
        lastSampleTime = now

        var out = PlayerInput()

        // Keyboard input with progressive fine-aim ramp when tapping A/D or Left/Right.
        if isDown(Self.keyW) || isDown(Self.keyUp) { out.throttle += 1 }
        if isDown(Self.keyS) || isDown(Self.keyDown) { out.throttle -= 1 }
        var rawSteer: Float = 0
        if isDown(Self.keyD) || isDown(Self.keyRight) { rawSteer += 1 }
        if isDown(Self.keyA) || isDown(Self.keyLeft) { rawSteer -= 1 }
        if abs(rawSteer) > 0 {
            keySteerHoldTime = min(1.0, keySteerHoldTime + dt)
            let t = min(1.0, keySteerHoldTime / 0.36)
            // First tap starts gentle (~28%) for crisp micro-aiming, curves smoothly to 100%.
            let scale = 0.28 + 0.72 * (t * t)
            out.steer = rawSteer * scale
        } else {
            keySteerHoldTime = 0
        }

        if isDown(Self.keyA) || isDown(Self.keyW) || isDown(Self.keyUp) { out.leftTread += 1 }
        if isDown(Self.keyZ) || isDown(Self.keyS) || isDown(Self.keyDown) { out.leftTread -= 1 }
        if isDown(Self.keyK) { out.rightTread += 1 }
        if isDown(Self.keyM) { out.rightTread -= 1 }

        if fireQueued || isDown(Self.keySpace) {
            out.firePressed = true
            fireQueued = false
        }

        // Game controller input with logarithmic/exponential precision curve for fine turret aiming.
        if session.isJoystickActive, let pad = monitor.extendedGamepad {
            let ly = Self.precisionCurve(pad.leftThumbstick.yAxis.value, deadzone: 0.09, exponent: 1.5)
            let lx = Self.precisionCurve(pad.leftThumbstick.xAxis.value, deadzone: 0.08, exponent: 2.4)
            let leftTreadStick = Self.precisionCurve(pad.leftThumbstick.yAxis.value, deadzone: 0.08, exponent: 2.2)
            let rightTreadStick = Self.precisionCurve(pad.rightThumbstick.yAxis.value, deadzone: 0.08, exponent: 2.2)
            let rt = pad.rightTrigger.value
            let lt = pad.leftTrigger.value

            if abs(ly) > 0 || abs(lx) > 0 {
                out.throttle = max(-1, min(1, ly))
                out.steer = max(-1, min(1, lx))
            }
            if pad.dpad.up.isPressed { out.throttle = 1; out.leftTread = 1; out.rightTread = 1 }
            if pad.dpad.down.isPressed { out.throttle = -1; out.leftTread = -1; out.rightTread = -1 }
            if pad.dpad.left.isPressed { out.steer = -1; out.leftTread = -1; out.rightTread = 1 }
            if pad.dpad.right.isPressed { out.steer = 1; out.leftTread = 1; out.rightTread = -1 }

            if abs(leftTreadStick) > 0 || abs(rightTreadStick) > 0 {
                out.leftTread = max(-1, min(1, leftTreadStick))
                out.rightTread = max(-1, min(1, rightTreadStick))
            }

            if !pad.buttonA.isPressed { ignorePadAUntilRelease = false }
            let aFire = pad.buttonA.isPressed && !ignorePadAUntilRelease
            if aFire || rt > 0.35 || pad.rightShoulder.isPressed {
                out.firePressed = true
            }
            if lt > 0.35 {
                out.throttle = -lt
                out.leftTread = -lt
                out.rightTread = -lt
            }
        }

        return out
    }

    func updateLightBar(sim: Simulation) {
        guard monitor.hasController else { return }
        if sim.mode == .paused {
            monitor.setLightColor(SIMD3(0.2, 0.35, 0.9))
        } else if sim.extraLifeBannerTimer > 0 {
            monitor.setLightColor(SIMD3(0.25, 1.0, 0.48))
        } else if sim.player.hitFlash > 0.15 {
            monitor.setLightColor(SIMD3(1.0, 0.12, 0.08))
        } else if sim.hasActiveMissile && fmodf(sim.time * 8.0, 1.0) < 0.5 {
            monitor.setLightColor(SIMD3(1.0, 0.25, 0.08))
        } else if sim.nearestEnemyDistance() ?? 999 < 55 {
            monitor.setLightColor(SIMD3(1.0, 0.55, 0.1))
        } else {
            monitor.setLightColor(SIMD3(0.18, 0.85, 0.32))
        }
    }
}
