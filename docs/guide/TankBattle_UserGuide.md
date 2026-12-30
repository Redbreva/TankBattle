---
title: Tank Battle
subtitle: macOS Native Edition — Version 1.0.2
cover: ../hero_hires.png
cover_alt: Tank Battle Hi-Res desert basin with armored tank and flying saucer
palette: 3A2016 B85420 F5DEC0
---

Pilot an armored tank across a sun-scorched volcanic basin in **Tank Battle**, a native macOS first-person 3D combat game inspired by the classic 1980s **BBC Micro** (*Battle Tank*) and arcade wireframe tank tradition.

Switch instantaneously at any time (**F12**) between the modern **2027 Hi-Res** 3D battlefield — with detailed armored vehicles, soft sunlight shadows, HDR bloom, and canyon-echo spatial audio — and the authentic **1984 BBC Micro** green-and-red wireframe view with classic square-wave sound.

# Background

First-person wireframe tank combat arrived in arcades in 1980 and reached British home computers through beloved BBC Micro classics such as Superior Software’s *Battle Tank* (1984). Those early games proved that a flat horizon, jagged mountain peaks, and simple cover blocks could create tense tactical duels.

This macOS edition preserves that clean tactical loop — one live shell at a time, radar tracking, pyramids and bunkers for cover, and both single-stick and dual-tread tank steering — while pairing it with a fully rendered **3D Hi-Res mode**, completely **synthesised stereo audio** (zero recorded samples), and full **DualSense / Xbox controller** support.

# Gallery

| ![Hi-Res title screen](../title_hires.png) | ![Hi-Res combat with incoming alert](../action_hires.png) |
|---|---|
| ![BBC Micro title screen (F12)](../title_bbc.png) | ![BBC Micro combat with saucer (F12)](../action_bbc.png) |

\pagebreak

# How to Play

Hold the basin against advancing enemy armor while using pyramids, concrete bunkers, and basalt monoliths to break line of sight.

- **Goal:** Outmanoeuvre and destroy enemy tanks, guided missiles, and supertanks while taking bonus shots at drifting flying saucers.
- **One Shell at a Time:** You can only have **one player shell in flight** at once, so line up your sights carefully before firing.
- **Watch for Telegraphs:** Enemy tanks pause, flash their turret and barrel, and emit a rising warning chirp just before firing. Pivot or reverse behind cover to dodge incoming shots.
- **Incoming Alerts:** When an enemy shell or homing missile approaches inside your danger corridor, an **INCOMING** indicator flashes near the top of the viewport with directional arrows.
- **Lives & Extra Tanks:** You begin with **3 tanks**. An extra tank is awarded every **15,000 points** (up to a maximum of 5). When hit, the world keeps moving — any shell you already fired can still score a hit!

## Scoring

| Target | Points | Tactical Notes |
|---|---|---|
| Enemy Tank | 1,000 | Standard patrol and flanker; pauses and flashes before firing |
| Guided Missile | 2,000 | Weaving fast threat — shoot it straight on or lead it into cover |
| Supertank | 3,000 | Faster, sharper armor appearing after your third kill |
| Bonus Flying Saucer | 5,000 | Peaceful high-altitude target gliding across the sky |

# The Screen & Function Keys

The game runs in a fixed **4:3 picture (1024 × 768)** above a strip of twelve red BBC function keys, inside an aspect-locked window that scales smoothly in full screen.

- **Top bar:** your **SCORE** (left), the central sweeping **RADAR** scanner, and the **HIGH** score (right).
- **Bottom bar:** spare tank icons (left). Your active drive mode (**MODERN** or **CLASSIC**) is shown directly on key **F9**.
- **Function-key strip:** press a function key or click it directly. Blue keys are active; dimmed keys are unavailable right now.

## Function Keys

| Key | What It Does |
|---|---|
| F1 | **PLAY** from the title screen; **RESUME** when paused |
| F2 | **PAUSE** and resume gameplay |
| F3 | **SOUND** effects on / off |
| F4 | **MUSIC** / dusk atmosphere on / off |
| F5 | **HI-SCORES:** view the top five commanders (title screen) |
| F6 | **CONTROLS:** view keyboard, controller bindings, and battery level (title screen) |
| F7 | **BRIEFING:** tactics, targets, and scoring (title screen) |
| F8 | **CONTROL:** switch between **KEYS** and **JOYSTICK** |
| F9 | **DRIVE:** toggle between **MODERN** and **CLASSIC** dual-tread steering |
| F10 | **FULLSCRN:** toggle full screen |
| F11 | **END GAME / TITLE:** end the current run and return to the title screen |
| F12 | **HI-RES:** switch live between **2027 Hi-Res** 3D and **1984 BBC Micro** wireframes |

\pagebreak

# Controls & Game Controllers

The keyboard always works. When a **DualSense or Xbox controller** is connected, press **F8** (on the title screen or while paused) to switch to **JOYSTICK** mode with haptic recoil, explosion rumble, and light-bar alerts. If a controller disconnects mid-game, the game **pauses automatically** — reconnect to resume straight back on controller, or continue on keyboard. A non-blocking low-battery banner appears when charge falls to **20% or below**. You can also pause, switch drive mode, or end the current game from the **Game** menu.

Both steering modes use a smooth precision curve near the centre of the stick (and a gentle progressive tap ramp on keyboard) so you can make fine aiming adjustments while still turning quickly at full deflection.

| Action | Keyboard | DualSense / Xbox (F8 JOYSTICK) |
|---|---|---|
| Start | Space, Return, or F1 | ✕ / A |
| Modern Drive (F9) | W / S or ↑ / ↓ throttle · A / D or ← / → turn | Left stick (or D-pad) · L2 reverse |
| Classic Dual-Tread (F9) | A / Z left track · K / M right track | Left stick ↑/↓ (left) · Right stick ↑/↓ (right) · L2 reverse |
| Fire Cannon | Space or Return | ✕ / A, R2 / RT, or R1 / RB |
| Pause / Resume | F2 or Esc | Options / Menu |
| Back / Close Page | Esc or F11 | ○ / B |
| Drive Mode / Display | F9 · F12 | — |
| Full Screen / End Game | F10 · F11 | — |

# Display, Audio & Saves

- **Display Modes:** Press **F12** at any time to swap between the fully rendered **2027 Hi-Res** 3D desert battlefield and the crisp **1984 BBC Micro** wireframe display. Your choice is remembered on next launch.
- **Audio:** Every sound is generated live from scratch with no recorded samples. BBC mode produces authentic square-wave tones and filtered noise; Hi-Res mode synthesises diesel rumble, track clatter, cannon thumps, Doppler missile howls, saucer shimmer, and desert canyon echo with stereo panning.
- **Saved High Scores:** Top five scores and initials are saved automatically in `~/Library/Application Support/TankBattle/highscores.json`.

# Credits

- **Heritage:** Inspired by *Battle Tank* (Superior Software, 1984, BBC Micro) and the classic 1980 arcade vector tank combat tradition.
- **macOS Edition:** Native Swift, AppKit, Metal, AVFoundation, GameController, and CoreHaptics build with Blender-authored 3D models and zero external runtime dependencies.
