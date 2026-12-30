# Tank Battle — Web Edition

Playable browser version of **Tank Battle**, loading the exact AO-baked Blender 3D models (`TankAssets.mesh`) into **WebGL 2** with live **`F12`** toggling to the **1984 BBC Micro** wireframe view and **100% scratch-synthesised Web Audio**.

```zsh
./web.sh build    # Outputs to ~/Developer/Builds/TankBattle-Web/site
./web.sh serve    # Serves locally at http://127.0.0.1:8154/
```

## Controls
- **Start / Fire:** `Space` / `Return` (or `A` / `R2` / `R1` on controller)
- **Drive (`F9`):** `MODERN` (`W/S` or `↑/↓`, `A/D` or `←/→`, left stick) or `CLASSIC` (`A/Z` & `K/M`, twin sticks, `L2` reverse)
- **Function Keys:** Click the red `F1–F12` strip or press `F1–F12` (`F12` toggles **Hi-Res 3D** / **BBC Micro**, `F3`/`F4` audio/music, `F5` high scores, `F6` controls, `F7` briefing, `F8` controller, `F10` full screen)
