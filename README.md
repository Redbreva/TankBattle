# Tank Battle

A native macOS first-person 3D tank combat game capturing the spirit of 1980s **BBC Micro** (*Battle Tank*) and arcade vector tank battles — built in **Swift 6**, **Metal**, **AVFoundation**, **GameController**, and **CoreHaptics** with **`BBCGameKit 1.4.0`**.

Press **`F12`** at any time to switch live between:
- **1984 BBC Micro:** Crisp green-and-red-on-black wireframe world, jagged mountain & volcano skyline, radar scanner, cracked windscreen damage overlay, and **SN76489-style square-wave + LFSR noise** audio.
- **2027 Hi-Res:** Fully rendered **HDR PBR Metal** desert battlefield using **AO-baked Blender 3D models** (`TankAssets.mesh`), dual-cascade PCF soft shadows, separable Gaussian bloom, ACES Filmic tone mapping, tumbling 3D debris chunks, refracted cracked ballistic glass, and **100% scratch-synthesized spatial audio** (zero recordings, zero square waves).

## Features
- **Full enemy roster:** Tanks (`1,000`), Guided Missiles (`2,000`), Supertanks (`3,000`), and bonus Flying Saucers (`5,000`), with pre-fire visual/audio telegraphs, directional `INCOMING` alerts, and an extra tank every `15,000` points (up to 5).
- **Live `F9` drive switch:** **MODERN** (single-stick / `WASD` steering with fine-aim curve) or **CLASSIC** (authentic dual-tread `A/Z` & `K/M` or twin-stick control).
- **Zero-sample procedural audio:** Continuous Doppler-shifted missile howl, saucer shimmer, distance air-absorption low-pass filtering, cross-fed 3-tap stereo canyon echo, and DualSense / Xbox haptics & light-bar feedback.
- **Persistent top-5 high scores** with initials entry (`~/Library/Application Support/TankBattle/highscores.json`).

## Build & Test (Outside iCloud Drive)
All SwiftPM scratch files and app bundles are written to `~/Developer/Builds/TankBattle/`:

```zsh
./run_tests.sh        # Runs headless TankBattleCoreTests (17 tests)
./bundle_app.sh       # Builds & signs ~/Developer/Builds/TankBattle/Tank Battle.app
./package_release.sh  # Builds .dmg, .zip, SHA256SUMS, and TankBattle_UserGuide.pdf
```

To re-export the AO-baked 3D models from Blender:
```zsh
/Applications/Blender.app/Contents/MacOS/Blender --background --python Blender/export_models.py
```
