import { SynthAudio } from './audio.js';
import { WebGLWorld } from './webgl.js';

const W = 1024, H = 768;
const ARENA_HALF = 185;
const RADAR_RANGE = 165;
const FIXED_DT = 1 / 60;
const EXTRA_LIFE_STEP = 15000;
const HS_KEY = 'tankbattle.highscores.v1';
const HIRES_KEY = 'tankbattle.hires';

const wrapAngle = a => {
  let r = (a + Math.PI) % (Math.PI * 2);
  if (r < 0) r += Math.PI * 2;
  return r - Math.PI;
};

const precisionCurve = (v, dz = 0.08, exp = 2.4) => {
  const m = Math.abs(v);
  if (m <= dz) return 0;
  return (v >= 0 ? 1 : -1) * Math.pow(Math.min(1, (m - dz) / (1 - dz)), exp);
};

// World layout matching WorldMap.swift verbatim
function makeWorld() {
  const obstacles = [
    { x: -26, z:  38, radius: 6.5, height: 10.5, yaw:  0.25, kind: 'pyramid' },
    { x:  34, z:  48, radius: 6.0, height:  7.2, yaw: -0.35, kind: 'cube' },
    { x: -58, z: -12, radius: 7.0, height:  8.5, yaw:  0.60, kind: 'cube' },
    { x:  62, z: -24, radius: 7.5, height: 12.0, yaw:  0.10, kind: 'pyramid' },
    { x:   4, z:  96, radius: 8.5, height: 13.5, yaw:  0.45, kind: 'monolith' },
    { x: -74, z:  76, radius: 7.0, height: 11.0, yaw: -0.20, kind: 'pyramid' },
    { x:  82, z:  86, radius: 6.5, height:  8.0, yaw:  0.78, kind: 'cube' },
    { x: -18, z: -64, radius: 7.5, height: 11.5, yaw: -0.50, kind: 'monolith' },
    { x:  28, z: -88, radius: 7.0, height: 10.0, yaw:  0.20, kind: 'pyramid' },
    { x: -96, z: -78, radius: 8.0, height:  9.0, yaw:  0.35, kind: 'cube' },
  ];
  const horizon = [];
  for (let i = 0; i < 64; i++) {
    const a = (i / 64) * Math.PI * 2;
    let h = Math.max(0.10, 0.28 + Math.sin(a*5+0.4)*0.16 + Math.sin(a*13+1.9)*0.09 + Math.sin(a*23+0.7)*0.05);
    const da = Math.abs(wrapAngle(a - 0.32));
    let volcano = false;
    if (da < 0.34) {
      const cone = Math.max(0, 1 - da / 0.34);
      const rim = da < 0.045 ? (0.045 - da) * 2.1 : 0;
      h = Math.max(h, 0.25 + cone * 0.72 - rim);
      volcano = da < 0.09;
    }
    horizon.push({ angle: a, height: Math.min(1, h), isVolcano: volcano });
  }
  return { obstacles, horizon };
}

function loadScores() {
  try {
    const raw = JSON.parse(localStorage.getItem(HS_KEY) || 'null');
    if (Array.isArray(raw) && raw.length) return raw;
  } catch {}
  return [
    { name: 'BBC', score: 5000, kills: 5 },
    { name: 'ACE', score: 3000, kills: 3 },
    { name: 'TANK', score: 1000, kills: 1 },
  ];
}

function saveScores(list) {
  try { localStorage.setItem(HS_KEY, JSON.stringify(list)); } catch {}
}

class TankSim {
  constructor() {
    this.world = makeWorld();
    this.mode = 'title';
    this.driveMode = 'modern';
    this.highScores = loadScores();
    this.highScore = this.highScores[0]?.score || 5000;
    this.score = 0; this.lives = 3; this.kills = 0;
    this.time = 0; this.radarAngle = 0; this.radarPingTimer = 1.0;
    this.respawnTimer = 0; this.enemyRespawnTimer = 0; this.hitFreezeTimer = 0;
    this.saucerCooldown = 22; this.nextExtraLife = EXTRA_LIFE_STEP;
    this.statusMsg = ''; this.statusTimer = 0;
    this.pendingInitials = '';
    this.nextId = 1;
    this.player = this._newPlayer();
    this.enemies = []; this.shells = []; this.explosions = []; this.puffs = []; this.debris = [];
    this.soundQueue = [];
    this.lastDust = 0;
    this.setupTitle();
  }

  _newPlayer() {
    return {
      x: 0, z: 0, heading: 0, speed: 0, turnRate: 0, left: 0, right: 0, treadPhase: 0,
      recoil: 0, muzzleFlash: 0, pitchRock: 0, screenShake: 0, hitFlash: 0, crackLevel: 0,
      reload: 0, invuln: 0, radius: 2.6,
      get fwdX() { return Math.sin(this.heading); },
      get fwdZ() { return Math.cos(this.heading); },
      get rightX() { return Math.cos(this.heading); },
      get rightZ() { return -Math.sin(this.heading); },
    };
  }

  setupTitle() {
    this.player = this._newPlayer();
    this.player.heading = 0.08;
    this.shells = []; this.explosions = []; this.puffs = []; this.debris = [];
    this.enemies = [{ id: this.nextId++, kind: 'tank', x: -9, y: 0, z: 54, heading: Math.PI*0.88, speed: 0, treadPhase: 0, recoil: 0, fireCooldown: 3.4, telegraphTimer: 0, aiTimer: 1.8, aiState: 'approach', tx: 0, tz: 0, radius: 2.6, alive: true }];
    this.statusMsg = ''; this.statusTimer = 0;
  }

  startGame() {
    this.mode = 'playing';
    this.score = 0; this.lives = 3; this.kills = 0;
    this.respawnTimer = 0; this.enemyRespawnTimer = 0; this.hitFreezeTimer = 0;
    this.saucerCooldown = 18 + Math.random() * 10;
    this.nextExtraLife = EXTRA_LIFE_STEP;
    this.statusMsg = 'WAVE 1'; this.statusTimer = 2.0;
    this.pendingInitials = '';
    this.player = this._newPlayer(); this.player.z = -12; this.player.invuln = 2.4;
    this.shells = []; this.explosions = []; this.puffs = []; this.debris = []; this.enemies = [];
    this.soundQueue.push({ type: 'start' });
    this._spawnPrimary(0.16);
    this.radarPingTimer = 0.85;
  }

  get isActive() { return this.mode === 'playing' || this.mode === 'paused'; }

  _isBlocked(ax, az, bx, bz, pad = 0.4) {
    const dx = bx - ax, dz = bz - az, l2 = dx*dx + dz*dz;
    if (l2 < 1e-4) return false;
    for (const o of this.world.obstacles) {
      const r = o.radius + pad;
      const t = Math.max(0, Math.min(1, ((o.x-ax)*dx + (o.z-az)*dz) / l2));
      const ex = o.x - (ax+dx*t), ez = o.z - (az+dz*t);
      if (ex*ex + ez*ez < r*r) return true;
    }
    return false;
  }

  _resolveCircle(obj, r) {
    let hit = false;
    for (const o of this.world.obstacles) {
      const md = o.radius + r, dx = obj.x - o.x, dz = obj.z - o.z, d2 = dx*dx + dz*dz;
      if (d2 < md*md) {
        const d = Math.sqrt(Math.max(d2, 1e-4));
        obj.x = o.x + (dx/d)*md; obj.z = o.z + (dz/d)*md; hit = true;
      }
    }
    const lim = ARENA_HALF - r;
    if (obj.x > lim) { obj.x = lim; hit = true; }
    if (obj.x < -lim) { obj.x = -lim; hit = true; }
    if (obj.z > lim) { obj.z = lim; hit = true; }
    if (obj.z < -lim) { obj.z = -lim; hit = true; }
    return hit;
  }

  _obsHit(x, y, z) {
    for (const o of this.world.obstacles) {
      if (y > o.height) continue;
      const f = o.kind === 'pyramid' ? Math.max(0.08, 1 - y / Math.max(o.height, 0.1)) : 1;
      const r = o.radius * f;
      if (Math.hypot(x - o.x, z - o.z) < r) return true;
    }
    return false;
  }

  spatial(x, z) {
    const dx = x - this.player.x, dz = z - this.player.z;
    const dist = Math.max(1, Math.hypot(dx, dz));
    const pan = Math.max(-1, Math.min(1, (dx*this.player.rightX + dz*this.player.rightZ) / dist));
    return { pan, dist };
  }

  get incomingBearing() {
    let bestD = 999, bestA = null;
    for (const s of this.shells) {
      if (s.fromPlayer) continue;
      const dx = s.x - this.player.x, dz = s.z - this.player.z, d = Math.hypot(dx, dz);
      if (d < 88 && d > 1) {
        const spd = Math.max(0.1, Math.hypot(s.vx, s.vz));
        if ((-dx*s.vx - dz*s.vz) / (d*spd) > 0.72 && d < bestD) {
          bestD = d; bestA = wrapAngle(Math.atan2(dx, dz) - this.player.heading);
        }
      }
    }
    for (const e of this.enemies) {
      if (e.alive && e.kind === 'missile') {
        const dx = e.x - this.player.x, dz = e.z - this.player.z, d = Math.hypot(dx, dz);
        if (d < 105 && d < bestD) { bestD = d; bestA = wrapAngle(Math.atan2(dx, dz) - this.player.heading); }
      }
    }
    return bestA;
  }

  qualifies(s) { return s > 0 && (this.highScores.length < 5 || s > (this.highScores[this.highScores.length-1]?.score || 0)); }

  submitInitials(raw) {
    const name = (raw || '').toUpperCase().replace(/[^A-Z0-9]/g, '').slice(0, 4) || 'ACE';
    this.highScores.push({ name, score: this.score, kills: this.kills });
    this.highScores.sort((a, b) => b.score - a.score);
    this.highScores = this.highScores.slice(0, 5);
    this.highScore = this.highScores[0].score;
    saveScores(this.highScores);
    this.mode = 'gameOver';
  }

  _spawnPrimary(bias) {
    const kind = (this.kills >= 2 && this.kills % 4 === 2) ? 'missile' : (this.kills >= 3 && this.kills % 3 === 0) ? 'supertank' : 'tank';
    let bx = 0, bz = 76;
    for (let i = 0; i < 28; i++) {
      const a = (bias != null && i < 6) ? this.player.heading + bias + (Math.random()-0.5)*0.4 : (Math.random()*2-1)*Math.PI;
      const d = (kind === 'missile' ? 96 : 78) + Math.random() * 44;
      const cx = this.player.x + Math.sin(a)*d, cz = this.player.z + Math.cos(a)*d;
      if (Math.abs(cx) > ARENA_HALF - 18 || Math.abs(cz) > ARENA_HALF - 18) continue;
      if (this.world.obstacles.some(o => Math.hypot(o.x-cx, o.z-cz) < o.radius + 9)) continue;
      bx = cx; bz = cz; break;
    }
    const face = Math.atan2(this.player.x - bx, this.player.z - bz);
    const off = (kind === 'tank' && this.kills < 2) ? (0.5 + Math.random()*0.5)*(Math.random()<0.5?-1:1) : 0;
    const ramp = Math.min(1, this.kills / 10);
    this.enemies.push({
      id: this.nextId++, kind, x: bx, y: kind === 'missile' ? 1.6 : 0, z: bz,
      heading: wrapAngle(face + off), speed: 0, treadPhase: 0, recoil: 0,
      fireCooldown: kind === 'supertank' ? 2.8 - ramp*0.7 : 3.6 - ramp*0.9,
      telegraphTimer: 0, aiTimer: 1.8, aiState: 'approach', tx: 0, tz: 0,
      radius: kind === 'supertank' ? 2.9 : kind === 'missile' ? 2.0 : 2.6, alive: true,
    });
    if (kind === 'missile') { this.statusMsg = 'MISSILE INBOUND!'; this.statusTimer = 2.0; }
    else if (kind === 'supertank') { this.statusMsg = 'SUPERTANK!'; this.statusTimer = 1.8; }
    this.soundQueue.push({ type: 'alert' });
  }

  _spawnSaucer() {
    const side = Math.random() < 0.5 ? -1 : 1;
    const startX = side * 125;
    let startZ = Math.max(-95, Math.min(95, this.player.z + 48 + Math.random()*40));
    for (const o of this.world.obstacles) {
      const minD = o.radius + 8.0;
      if (Math.hypot(startX - o.x, startZ - o.z) < minD) {
        startZ = o.z + (startZ >= o.z ? minD : -minD);
      }
    }
    startZ = Math.max(-95, Math.min(95, startZ));
    this.enemies.push({
      id: this.nextId++, kind: 'saucer', x: startX, y: 4.8,
      z: startZ,
      heading: side < 0 ? Math.PI*0.5 : -Math.PI*0.5, speed: 11.5, treadPhase: 0,
      recoil: 0, fireCooldown: 99, telegraphTimer: 0, aiTimer: 99, aiState: 'patrol', tx: 0, tz: 0,
      radius: 3.6, alive: true,
    });
    this.statusMsg = 'BONUS SAUCER'; this.statusTimer = 2.0;
    this.soundQueue.push({ type: 'alert' });
  }

  _spawnExplosion(x, y, z, scale, big) {
    this.explosions.push({ x, y, z, age: 0, duration: big ? 1.45 : 0.65, scale });
    const sp = this.spatial(x, z);
    this.soundQueue.push({ type: 'explosion', pan: sp.pan, dist: sp.dist, big });
    const cnt = big ? 20 : 7;
    for (let j = 0; j < cnt; j++) {
      const a = Math.random()*Math.PI*2, spd = (1.5 + Math.random()*(big?14:4.5))*scale;
      const isFire = j < cnt * 3 / 5;
      this.puffs.push({ x: x+(Math.random()-0.5)*1.2, y: y+Math.random()*0.8, z: z+(Math.random()-0.5)*1.2, vx: Math.cos(a)*spd, vy: (2.5+Math.random()*(big?11:3))*scale, vz: Math.sin(a)*spd, age: 0, duration: isFire ? 0.35+Math.random()*0.5 : 1.1+Math.random()*1.1, size: (isFire ? 1.8+Math.random()*1.8 : 2.2+Math.random()*2.2)*scale, isFire });
    }
    const cc = big ? 12 : 4;
    for (let j = 0; j < cc; j++) {
      const a = Math.random()*Math.PI*2, spd = (5+Math.random()*(big?17:5))*scale;
      this.debris.push({ x, y: y+0.5, z, vx: Math.cos(a)*spd, vy: (7+Math.random()*(big?13:4))*scale, vz: Math.sin(a)*spd, rotX: Math.random()*6, rotY: Math.random()*6, spinX: (Math.random()-0.5)*14, spinY: (Math.random()-0.5)*14, age: 0, duration: 1.8+Math.random()*1.4, size: (big ? 0.35+Math.random()*0.45 : 0.2+Math.random()*0.15)*scale, isHot: j < cc/3 });
    }
  }

  _addScore(pts) {
    this.score += pts;
    if (this.score > this.highScore) this.highScore = this.score;
    if (this.score >= this.nextExtraLife) {
      this.nextExtraLife += EXTRA_LIFE_STEP;
      if (this.lives < 5) {
        this.lives++;
        this.statusMsg = 'EXTRA TANK!'; this.statusTimer = 2.4;
        this.soundQueue.push({ type: 'extraLife' });
      }
    }
  }

  _hitPlayer() {
    this.lives--;
    this.player.hitFlash = 1.0; this.player.screenShake = 1.0;
    this.player.crackLevel = Math.min(3, 3 - this.lives);
    this.hitFreezeTimer = 0.08;
    this.soundQueue.push({ type: 'playerHit' });
    this._spawnExplosion(this.player.x, 1.5, this.player.z, 1.2, true);
    if (this.lives <= 0) {
      this.soundQueue.push({ type: 'gameOver' });
      if (this.qualifies(this.score)) { this.pendingInitials = ''; this.mode = 'enteringInitials'; }
      else this.mode = 'gameOver';
    } else {
      this.respawnTimer = 1.35;
    }
  }

  step(dt, input) {
    this.time += dt;
    if (['title','highScores','controls','briefing'].includes(this.mode)) {
      this.radarAngle = (this.radarAngle + dt * 2.2) % (Math.PI*2);
      this.player.heading = 0.08 + Math.sin(this.time * 0.22) * 0.18;
      if (this.enemies[0]) this.enemies[0].heading = Math.PI*0.88 + Math.sin(this.time*0.35)*0.25;
      this._updateEffects(dt);
      return;
    }
    if (this.mode === 'paused') return;
    if (this.mode === 'gameOver' || this.mode === 'enteringInitials') {
      this.player.screenShake = Math.max(0, this.player.screenShake - dt*2.4);
      this.player.hitFlash = Math.max(0, this.player.hitFlash - dt*2.2);
      this.player.muzzleFlash = Math.max(0, this.player.muzzleFlash - dt*10);
      this.player.recoil = Math.max(0, this.player.recoil - dt*4);
      this._updateEffects(dt);
      return;
    }

    if (this.statusTimer > 0) this.statusTimer -= dt;
    if (this.hitFreezeTimer > 0) {
      this.hitFreezeTimer -= dt;
      this._updateShells(dt);
      this._updateEffects(dt);
      return;
    }
    this.radarAngle = (this.radarAngle + dt * 3.1) % (Math.PI*2);
    const hasMissile = this.enemies.some(e => e.alive && e.kind === 'missile');
    const nearD = Math.min(999, ...this.enemies.filter(e => e.alive && e.kind !== 'saucer').map(e => Math.hypot(e.x-this.player.x, e.z-this.player.z)));
    this.radarPingTimer -= dt;
    if (this.radarPingTimer <= 0) {
      const alert = hasMissile || nearD < 55;
      this.radarPingTimer = alert ? 0.52 : nearD < 115 ? 0.98 : 1.55;
      this.soundQueue.push({ type: 'radar', alert });
    }

    if (this.respawnTimer > 0) {
      this.respawnTimer -= dt;
      this.player.screenShake = Math.max(0, this.player.screenShake - dt*2.6);
      this.player.hitFlash = Math.max(0, this.player.hitFlash - dt*2.4);
      this.player.muzzleFlash = Math.max(0, this.player.muzzleFlash - dt*10);
      this.player.recoil = Math.max(0, this.player.recoil - dt*4);
      this._updateEnemies(dt);
      this._updateShells(dt);
      this._updateEffects(dt);
      if (this.respawnTimer <= 0) {
        this.player.x = 0; this.player.z = 0; this.player.speed = 0; this.player.turnRate = 0; this.player.hitFlash = 0; this.player.invuln = 2.4;
        this.shells = this.shells.filter(s => s.fromPlayer);
        if (!this.enemies.some(e => e.alive && e.kind !== 'saucer')) this._spawnPrimary(0.45);
      }
      return;
    }

    this._updatePlayer(dt, input);
    this._updateEnemies(dt);
    this._updateShells(dt);
    this._updateEffects(dt);

    this.saucerCooldown -= dt;
    if (this.saucerCooldown <= 0 && !this.enemies.some(e => e.alive && e.kind === 'saucer')) {
      this._spawnSaucer(); this.saucerCooldown = 26 + Math.random()*14;
    }
    if (!this.enemies.some(e => e.alive && e.kind !== 'saucer')) {
      this.enemyRespawnTimer -= dt;
      if (this.enemyRespawnTimer <= 0) this._spawnPrimary(null);
    }
  }

  _updatePlayer(dt, input) {
    const p = this.player;
    let tl, tr;
    if (this.driveMode === 'classic') {
      tl = Math.max(-1, Math.min(1, input.leftTread));
      tr = Math.max(-1, Math.min(1, input.rightTread));
    } else {
      const th = Math.max(-1, Math.min(1, input.throttle));
      const st = Math.max(-1, Math.min(1, input.steer));
      tl = Math.max(-1, Math.min(1, th + st*0.9));
      tr = Math.max(-1, Math.min(1, th - st*0.9));
    }
    p.left += (tl - p.left) * Math.min(1, dt * 8.2);
    p.right += (tr - p.right) * Math.min(1, dt * 8.2);
    const avg = (p.left + p.right) * 0.5, diff = p.left - p.right;
    const prev = p.speed;
    p.speed += ((avg >= 0 ? avg*20.5 : avg*13.0) - p.speed) * Math.min(1, dt*8.5);
    p.turnRate = diff * 0.5 * 1.42 * (this.driveMode === 'modern' ? 1.15 : 1.0);
    p.heading = wrapAngle(p.heading + p.turnRate * dt);
    p.x += p.fwdX * p.speed * dt; p.z += p.fwdZ * p.speed * dt;
    if (this._resolveCircle(p, p.radius)) p.speed *= 0.45;
    for (const e of this.enemies) {
      if (!e.alive || e.kind === 'saucer') continue;
      const dx = p.x - e.x, dz = p.z - e.z, md = p.radius + e.radius, d2 = dx*dx + dz*dz;
      if (d2 < md*md) {
        if (e.kind === 'missile' && p.invuln <= 0) { e.alive = false; this._hitPlayer(); return; }
        const d = Math.sqrt(Math.max(d2, 0.001)); p.x = e.x + (dx/d)*md; p.z = e.z + (dz/d)*md; p.speed *= 0.35;
      }
    }
    const acc = (p.speed - prev) / Math.max(dt, 0.001);
    p.pitchRock += (Math.max(-0.045, Math.min(0.045, -acc*0.0013)) - p.pitchRock) * Math.min(1, dt*9);
    p.treadPhase += (Math.abs(p.left) + Math.abs(p.right)) * 2.5 * dt;
    p.recoil = Math.max(0, p.recoil - dt*4.2);
    p.muzzleFlash = Math.max(0, p.muzzleFlash - dt*11);
    p.screenShake = Math.max(0, p.screenShake - dt*3.5);
    p.hitFlash = Math.max(0, p.hitFlash - dt*2.6);
    p.reload = Math.max(0, p.reload - dt);
    p.invuln = Math.max(0, p.invuln - dt);

    this.lastDust += Math.abs(p.speed) * dt;
    if (this.lastDust > 4.2) {
      this.lastDust = 0;
      const bx = p.x - p.fwdX*3.2, bz = p.z - p.fwdZ*3.2;
      for (const s of [-1.5, 1.5]) {
        this.puffs.push({ x: bx+p.rightX*s, y: 0.4, z: bz+p.rightZ*s, vx: (Math.random()-0.5)*1.8, vy: 0.6+Math.random()*0.9, vz: (Math.random()-0.5)*1.8, age: 0, duration: 0.9+Math.random()*0.6, size: 1.2+Math.random(), isFire: false });
      }
    }

    if (input.fire && !this.shells.some(s => s.fromPlayer) && p.reload <= 0) {
      const sx = p.x + p.fwdX*4.6, sz = p.z + p.fwdZ*4.6;
      this.shells.push({ x: sx, y: 1.95, z: sz, vx: p.fwdX*94, vy: 0.32, vz: p.fwdZ*94, fromPlayer: true, life: 3.1 });
      p.recoil = 1; p.muzzleFlash = 1; p.pitchRock += 0.032; p.screenShake = Math.max(p.screenShake, 0.36); p.reload = 0.22;
      this.soundQueue.push({ type: 'playerCannon' });
      this.puffs.push({ x: sx, y: 2.0, z: sz, vx: p.fwdX*4.5, vy: 0.8, vz: p.fwdZ*4.5, age: 0, duration: 0.65, size: 1.5, isFire: false });
    }
  }

  _updateEnemies(dt) {
    const ramp = Math.min(1, this.kills / 10);
    this.enemies = this.enemies.filter(e => {
      if (!e.alive) return false;
      if (e.kind === 'saucer') {
        const dirX = Math.sin(e.heading) >= 0 ? 1 : -1;
        let steerZ = 0;
        for (const o of this.world.obstacles) {
          const clearance = o.radius + e.radius + 4.5;
          const aheadX = (o.x - e.x) * dirX;
          const dz = e.z - o.z;
          if (aheadX > -clearance && aheadX < clearance + 16 && Math.abs(dz) < clearance + 6) {
            const weight = Math.max(0, 1 - Math.max(0, aheadX) / (clearance + 16));
            const side = dz === 0 ? (e.id % 2 === 0 ? 1 : -1) : (dz > 0 ? 1 : -1);
            steerZ += side * (0.4 + weight * 1.4);
          }
        }
        e.x += dirX * e.speed * dt;
        e.z += Math.max(-e.speed * 0.9, Math.min(e.speed * 0.9, steerZ * e.speed)) * dt;
        for (const o of this.world.obstacles) {
          const minD = o.radius + e.radius + 0.5;
          const dx = e.x - o.x, dz = e.z - o.z;
          const d2 = dx * dx + dz * dz;
          if (d2 < minD * minD) {
            const d = Math.sqrt(Math.max(d2, 0.0001));
            e.x = o.x + (dx / d) * minD;
            e.z = o.z + (dz / d) * minD;
          }
        }
        e.z = Math.max(-ARENA_HALF + 18, Math.min(ARENA_HALF - 18, e.z));
        e.y = 4.8 + Math.sin(this.time*2.4+e.id)*0.65;
        e.treadPhase += dt*3;
        return Math.abs(e.x) <= ARENA_HALF - 6;
      }
      if (e.kind === 'missile') {
        const dx = this.player.x-e.x, dz = this.player.z-e.z, d = Math.max(0.01, Math.hypot(dx, dz));
        const want = wrapAngle(Math.atan2(dx, dz) + (d > 26 ? Math.sin(this.time*3.6+e.id)*0.34 : 0));
        e.heading = wrapAngle(e.heading + Math.max(-1.55*dt, Math.min(1.55*dt, wrapAngle(want-e.heading))));
        const spd = 15.5 + ramp*3.5;
        e.x += Math.sin(e.heading)*spd*dt; e.z += Math.cos(e.heading)*spd*dt; e.y = 1.6 + Math.sin(this.time*8)*0.25; e.treadPhase += dt*5;
        if (this._obsHit(e.x, 1.5, e.z)) { this._spawnExplosion(e.x, 1.6, e.z, 0.9, true); this.enemyRespawnTimer = 2.0; return false; }
        return true;
      }
      e.recoil = Math.max(0, e.recoil - dt*3); e.fireCooldown = Math.max(0, e.fireCooldown - dt); e.aiTimer -= dt;
      const dx = this.player.x-e.x, dz = this.player.z-e.z, dist = Math.max(0.01, Math.hypot(dx, dz));
      const angP = Math.atan2(dx, dz);
      const canSee = !this._isBlocked(e.x, e.z, this.player.x, this.player.z, 0.4);
      if (e.telegraphTimer > 0) {
        e.telegraphTimer -= dt; e.speed *= Math.max(0, 1 - dt*7);
        if (e.telegraphTimer <= 0 && canSee && this.player.invuln <= 0) {
          const sp = e.kind === 'supertank' ? 42*1.24 : 42;
          const spread = (e.kind === 'supertank' ? 0.09 - ramp*0.04 : 0.14 - ramp*0.07) * (Math.random()*2-1);
          const a = e.heading + spread;
          this.shells.push({ x: e.x+Math.sin(e.heading)*4.6, y: 1.9, z: e.z+Math.cos(e.heading)*4.6, vx: Math.sin(a)*sp, vy: 0.2, vz: Math.cos(a)*sp, fromPlayer: false, life: 3.6 });
          e.recoil = 1;
          e.fireCooldown = e.kind === 'supertank' ? 2.8 - ramp*0.6 + Math.random()*1.1 : 3.5 - ramp*0.8 + Math.random()*1.5;
          const s = this.spatial(e.x, e.z); this.soundQueue.push({ type: 'enemyCannon', pan: s.pan, dist: s.dist });
        }
        return true;
      }
      if (e.aiTimer <= 0) {
        if (canSee && dist < 118 && e.fireCooldown <= 0.6) { e.aiState = 'aim'; e.aiTimer = 1.2 + Math.random()*0.8; }
        else if (!canSee || dist < 38) {
          e.aiState = 'flank'; const side = Math.random()<0.5?-1:1;
          e.tx = e.x + Math.cos(angP)*side*38; e.tz = e.z - Math.sin(angP)*side*38; e.aiTimer = 1.8 + Math.random()*1.2;
        } else { e.aiState = 'approach'; e.aiTimer = 1.5 + Math.random()*1.3; }
      }
      const ms = e.kind === 'supertank' ? 10.5+ramp*2 : 7.0+ramp*1.6;
      const mt = e.kind === 'supertank' ? 1.05+ramp*0.25 : 0.72+ramp*0.22;
      const wantH = e.aiState === 'flank' ? Math.atan2(e.tx-e.x, e.tz-e.z) : angP;
      const wantS = e.aiState === 'aim' ? 0 : (e.aiState === 'flank' ? ms*0.9 : (dist>52 ? ms : ms*0.35));
      e.heading = wrapAngle(e.heading + Math.max(-mt*dt, Math.min(mt*dt, wrapAngle(wantH-e.heading))));
      e.speed += (wantS - e.speed)*Math.min(1, dt*4.5);
      e.x += Math.sin(e.heading)*e.speed*dt; e.z += Math.cos(e.heading)*e.speed*dt;
      if (this._resolveCircle(e, e.radius)) { e.aiState = 'flank'; e.aiTimer = 1.3; e.tx = e.x - dz/dist*32; e.tz = e.z + dx/dist*32; }
      e.treadPhase += Math.abs(e.speed)*0.55*dt;
      if (canSee && Math.abs(wrapAngle(angP-e.heading)) < 0.14 && e.fireCooldown <= 0 && dist < 122 && this.player.invuln <= 0) {
        e.telegraphTimer = e.kind === 'supertank' ? 0.50 : 0.68;
        const s = this.spatial(e.x, e.z); this.soundQueue.push({ type: 'telegraph', pan: s.pan, dist: s.dist });
      }
      return true;
    });
  }

  _updateShells(dt) {
    this.shells = this.shells.filter(s => {
      s.x += s.vx*dt; s.y += s.vy*dt; s.z += s.vz*dt; s.vy -= 1.05*dt; s.life -= dt;
      if (s.life <= 0 || s.y <= 0.05 || Math.abs(s.x) > ARENA_HALF || Math.abs(s.z) > ARENA_HALF) {
        this._spawnExplosion(s.x, Math.max(0.5, s.y), s.z, 0.45, false); return false;
      }
      if (this._obsHit(s.x, s.y, s.z)) {
        const sp = this.spatial(s.x, s.z); this.soundQueue.push({ type: 'ricochet', pan: sp.pan, dist: sp.dist });
        this._spawnExplosion(s.x, s.y, s.z, 0.55, false); return false;
      }
      if (s.fromPlayer) {
        for (const e of this.enemies) {
          if (!e.alive) continue;
          const hr = e.kind === 'saucer' ? e.radius + 0.55 : e.radius * (e.kind === 'supertank' ? 0.90 : e.kind === 'missile' ? 0.85 : 0.88);
          const my = e.kind === 'saucer' ? 8.2 : 3.4;
          if (Math.hypot(s.x-e.x, s.z-e.z) < hr && s.y >= 0 && s.y <= my) {
            e.alive = false;
            const pts = e.kind === 'saucer' ? 5000 : e.kind === 'supertank' ? 3000 : e.kind === 'missile' ? 2000 : 1000;
            this._addScore(pts);
            if (e.kind !== 'saucer') { this.kills++; this.enemyRespawnTimer = 2.2; }
            else { this.statusMsg = 'SAUCER +5000'; this.statusTimer = 2.0; }
            this._spawnExplosion(e.x, Math.max(1.8, e.y), e.z, e.kind === 'saucer' ? 1.8 : 1.5, true);
            this.player.screenShake = Math.max(this.player.screenShake, 0.42);
            return false;
          }
        }
      } else if (this.player.invuln <= 0 && this.respawnTimer <= 0 && Math.hypot(s.x-this.player.x, s.z-this.player.z) < this.player.radius+0.5 && s.y < 4.2) {
        this._hitPlayer(); return false;
      }
      return true;
    });
    this.enemies = this.enemies.filter(e => e.alive);
  }

  _updateEffects(dt) {
    this.explosions = this.explosions.filter(e => (e.age += dt) < e.duration);
    this.puffs = this.puffs.filter(p => {
      p.age += dt; if (p.age >= p.duration) return false;
      p.x += p.vx*dt; p.y = Math.max(0.2, p.y+p.vy*dt); p.z += p.vz*dt;
      p.vx *= Math.max(0, 1-dt*1.9); p.vz *= Math.max(0, 1-dt*1.9); p.vy += (p.isFire?2.5:1.1)*dt; p.size += (p.isFire?1.8:2.6)*dt;
      return true;
    }).slice(-200);
    this.debris = this.debris.filter(d => {
      d.age += dt; if (d.age >= d.duration) return false;
      d.vy -= 26*dt; d.x += d.vx*dt; d.y += d.vy*dt; d.z += d.vz*dt; d.rotX += d.spinX*dt; d.rotY += d.spinY*dt;
      if (d.y < d.size*0.4) { d.y = d.size*0.4; d.vy = Math.abs(d.vy)*0.34; d.vx *= 0.62; d.vz *= 0.62; d.spinX *= 0.55; d.spinY *= 0.55; }
      return true;
    }).slice(-100);
  }
}

// --- BBC Micro Wireframe Canvas2D + Shared Hi-Res HUD / Thickened Elite Radar / Detailed Lives Icons ---
function drawBBCWorld(ctx, sim) {
  ctx.fillStyle = '#000';
  ctx.fillRect(0, 0, W, H);
  const p = sim.player;
  const sx = p.screenShake > 0 ? Math.sin(sim.time*67)*p.screenShake*12 : 0;
  const sy = p.screenShake > 0 ? Math.cos(sim.time*59)*p.screenShake*10 : 0;
  const hy = 372 + p.pitchRock * 560 + sy;
  const F = 760, camH = 2.15;

  const line3D = (a, b, col) => {
    let ax = (a[0]-p.x)*p.rightX + (a[2]-p.z)*p.rightZ, az = (a[0]-p.x)*p.fwdX + (a[2]-p.z)*p.fwdZ, ay = a[1]-camH;
    let bx = (b[0]-p.x)*p.rightX + (b[2]-p.z)*p.rightZ, bz = (b[0]-p.x)*p.fwdX + (b[2]-p.z)*p.fwdZ, by = b[1]-camH;
    const near = 1.4;
    if (az < near && bz < near) return;
    if (az < near) { const t=(near-az)/(bz-az); ax+=(bx-ax)*t; ay+=(by-ay)*t; az=near; }
    else if (bz < near) { const t=(near-bz)/(az-bz); bx+=(ax-bx)*t; by+=(ay-by)*t; bz=near; }
    ctx.strokeStyle = col;
    ctx.beginPath();
    ctx.moveTo(W*0.5 + ax*F/az + sx, hy - ay*F/az);
    ctx.lineTo(W*0.5 + bx*F/bz + sx, hy - by*F/bz);
    ctx.stroke();
  };

  ctx.lineWidth = 2;
  // Horizon base + sparse speed ticks
  ctx.strokeStyle = '#0e6028'; ctx.beginPath(); ctx.moveTo(0, hy); ctx.lineTo(W, hy); ctx.stroke();
  const baseX = Math.floor(p.x/24)*24, baseZ = Math.floor(p.z/24)*24;
  for (let iz=-5; iz<=5; iz++) for (let ix=-5; ix<=5; ix++) {
    const gx = baseX+ix*24, gz = baseZ+iz*24;
    line3D([gx-1.2,0,gz],[gx+1.2,0,gz],'#0e6028');
    line3D([gx,0,gz-1.2],[gx,0,gz+1.2],'#0e6028');
  }

  // Mountain & volcano skyline
  const ring = sim.world.horizon;
  for (let i = 0; i < ring.length; i++) {
    const a = ring[i], b = ring[(i+1)%ring.length];
    const da = wrapAngle(a.angle - p.heading), db = wrapAngle(b.angle - p.heading);
    if (Math.abs(da) > 1.15 && Math.abs(db) > 1.15) continue;
    const x0 = W*0.5 + Math.tan(da)*F*0.85 + sx, y0 = hy - a.height*164;
    const x1 = W*0.5 + Math.tan(db)*F*0.85 + sx, y1 = hy - b.height*164;
    if (Math.abs(x0-x1) > W) continue;
    ctx.strokeStyle = (a.isVolcano || b.isVolcano) ? '#ff3a34' : '#1ec34c';
    ctx.beginPath(); ctx.moveTo(x0, y0); ctx.lineTo(x1, y1); ctx.stroke();
    if (i % 3 === 0) { ctx.strokeStyle = '#0e6028'; ctx.beginPath(); ctx.moveTo(x0, y0); ctx.lineTo(x0 + 20, hy); ctx.stroke(); }
  }

  // Obstacles
  for (const o of sim.world.obstacles) {
    const c = Math.cos(o.yaw), s = Math.sin(o.yaw), r = o.radius, h = o.height;
    const rot = (lx,ly,lz) => [o.x+lx*c+lz*s, ly, o.z-lx*s+lz*c];
    const col = Math.hypot(o.x-p.x, o.z-p.z) < 95 ? '#3cff6e' : '#1ec34c';
    if (o.kind === 'pyramid') {
      const b=[rot(-r,0,-r),rot(r,0,-r),rot(r,0,r),rot(-r,0,r)], top=[o.x,h,o.z];
      for (let i=0;i<4;i++) { line3D(b[i],b[(i+1)%4],col); line3D(b[i],top,col); }
    } else {
      const w = o.kind==='monolith' ? r*0.78 : r*0.92, d = o.kind==='monolith' ? r*0.55 : r*0.92;
      const b=[rot(-w,0,-d),rot(w,0,-d),rot(w,0,d),rot(-w,0,d)], t=[rot(-w,h,-d),rot(w,h,-d),rot(w,h,d),rot(-w,h,d)];
      for (let i=0;i<4;i++) { line3D(b[i],b[(i+1)%4],col); line3D(t[i],t[(i+1)%4],col); line3D(b[i],t[i],col); }
    }
  }

  // Enemies
  for (const e of sim.enemies) {
    if (!e.alive) continue;
    const ch = Math.cos(e.heading), sh = Math.sin(e.heading);
    const toW = (lx,ly,lz) => [e.x+lx*ch+lz*sh, ly+e.y, e.z-lx*sh+lz*ch];
    if (e.kind === 'saucer') {
      for (let i=0;i<8;i++) {
        const a0=i*Math.PI/4+e.treadPhase, a1=(i+1)*Math.PI/4+e.treadPhase;
        const o0=toW(Math.cos(a0)*4.2,0,Math.sin(a0)*4.2), o1=toW(Math.cos(a1)*4.2,0,Math.sin(a1)*4.2);
        const t0=toW(Math.cos(a0)*1.65,1.35,Math.sin(a0)*1.65), t1=toW(Math.cos(a1)*1.65,1.35,Math.sin(a1)*1.65);
        line3D(o0,o1,'#ffc341'); line3D(t0,t1,'#ff3a34'); line3D(o0,t0,'#ff3a34');
      }
      continue;
    }
    if (e.kind === 'missile') {
      const col = e.treadPhase % 1 < 0.5 ? '#ff3a34' : '#ffc341';
      const nose = toW(0,0,3.8), b=[toW(-0.9,-0.7,-2),toW(0.9,-0.7,-2),toW(0.9,0.7,-2),toW(-0.9,0.7,-2)];
      for (let i=0;i<4;i++) { line3D(b[i],b[(i+1)%4],col); line3D(b[i],nose,col); }
      continue;
    }
    const blink = e.telegraphTimer > 0 && (e.telegraphTimer*18)%1 < 0.5;
    const col = blink ? '#ebffe1' : e.kind === 'supertank' ? '#ff3a34' : '#3cff6e';
    const hw = e.kind==='supertank'?2.5:2.1, hl = e.kind==='supertank'?3.5:3.0;
    const h0=[toW(-hw,0.2,-hl),toW(hw,0.2,-hl),toW(hw,0.2,hl),toW(-hw,0.2,hl)];
    const u0=[toW(-hw*0.9,1.35,-hl*0.85),toW(hw*0.9,1.35,-hl*0.85),toW(hw*0.9,1.35,hl*0.85),toW(-hw*0.9,1.35,hl*0.85)];
    for (let i=0;i<4;i++) { line3D(h0[i],h0[(i+1)%4],col); line3D(u0[i],u0[(i+1)%4],col); line3D(h0[i],u0[i],col); }
    const tw = e.kind==='supertank'?1.55:1.25;
    const tb=[toW(-tw,1.35,-1.6),toW(tw,1.35,-1.6),toW(tw,1.35,1.6),toW(-tw,1.35,1.6)];
    const tt=[toW(-tw*0.72,2.35,-1.15),toW(tw*0.72,2.35,-1.15),toW(tw*0.72,2.35,1.15),toW(-tw*0.72,2.35,1.15)];
    for (let i=0;i<4;i++) { line3D(tb[i],tb[(i+1)%4],col); line3D(tt[i],tt[(i+1)%4],col); line3D(tb[i],tt[i],col); }
    line3D(toW(0,1.85,1.2-e.recoil*0.8), toW(0,1.85,4.7-e.recoil*0.8), col);
    if (e.telegraphTimer > 0) {
      line3D(toW(-0.7,1.85,4.7), toW(0.7,1.85,4.7), '#ff3a34');
      line3D(toW(0,1.15,4.7), toW(0,2.55,4.7), '#ff3a34');
    }
    line3D(toW(-0.6,2.35,-0.7), toW(-0.6,3.6,-0.7), col);
  }

  for (const s of sim.shells) {
    line3D([s.x,s.y,s.z], [s.x-s.vx*0.045,s.y-s.vy*0.045,s.z-s.vz*0.045], s.fromPlayer ? '#ebffe1' : '#ff3a34');
  }
  for (const ex of sim.explosions) {
    const t = ex.age/ex.duration, sp = (1.5+t*14)*ex.scale;
    const col = t<0.35 ? '#ebffe1' : t<0.7 ? '#ffc341' : '#961c18';
    for (let i=0;i<10;i++) {
      const a = i*Math.PI*2/10 + ex.y, dx=Math.cos(a)*sp, dz=Math.sin(a)*sp, dy=(0.4+((i*0.4)%0.8))*sp;
      line3D([ex.x+dx*0.55,ex.y+dy*0.55,ex.z+dz*0.55],[ex.x+dx,ex.y+dy,ex.z+dz],col);
    }
  }
  if (p.crackLevel > 0) {
    ctx.strokeStyle = '#961c18';
    ctx.beginPath(); ctx.moveTo(0,0); ctx.lineTo(148,124); ctx.lineTo(236,96); ctx.moveTo(148,124); ctx.lineTo(128,224); ctx.stroke();
  }
}

function drawTankIconHiRes(ctx, x, y) {
  ctx.fillStyle = '#242421';
  ctx.beginPath(); ctx.roundRect(x, y+18, 38, 10, 4.5); ctx.fill();
  ctx.fillStyle = '#57594d';
  for (let w=0; w<5; w++) { ctx.beginPath(); ctx.arc(x+6+w*6.8, y+23.5, 2.5, 0, Math.PI*2); ctx.fill(); }
  ctx.fillStyle = '#f59e38';
  ctx.beginPath(); ctx.moveTo(x+1,y+19); ctx.lineTo(x+37,y+19); ctx.lineTo(x+39,y+16); ctx.lineTo(x+30,y+13); ctx.lineTo(x+4,y+13); ctx.lineTo(x+2,y+16); ctx.closePath(); ctx.fill();
  ctx.fillStyle = '#ffd675';
  ctx.beginPath(); ctx.moveTo(x+10,y+13); ctx.lineTo(x+27,y+13); ctx.lineTo(x+24,y+7); ctx.lineTo(x+12,y+7); ctx.closePath(); ctx.fill();
  ctx.fillRect(x+13, y+4.5, 6, 2.5);
  ctx.strokeStyle = '#ffd675'; ctx.lineWidth = 1.2; ctx.beginPath(); ctx.moveTo(x+12.5,y+7); ctx.lineTo(x+11.5,y+0.5); ctx.stroke();
  ctx.fillStyle = '#dc8029'; ctx.fillRect(x+25, y+8.5, 19, 2.6);
  ctx.fillStyle = '#ffd675'; ctx.fillRect(x+31, y+7.8, 4.5, 4); ctx.fillRect(x+42.5, y+7.6, 3, 4.4);
}

function drawHUD(ctx, sim, isHiRes, padConnected) {
  if (!isHiRes) drawBBCWorld(ctx, sim);
  else ctx.clearRect(0, 0, W, H);

  if (['playing','paused','gameOver','enteringInitials'].includes(sim.mode)) {
    // Reticle
    const locked = sim.enemies.some(e => {
      if (!e.alive) return false;
      const dx=e.x-sim.player.x, dz=e.z-sim.player.z;
      return Math.hypot(dx,dz)<140 && Math.abs(wrapAngle(Math.atan2(dx,dz)-sim.player.heading))<0.045 && !sim._isBlocked(sim.player.x,sim.player.z,e.x,e.z,0);
    });
    const cx=512, cy=372;
    ctx.strokeStyle = locked ? '#ff3a34' : (isHiRes ? 'rgba(250,217,133,0.75)' : '#3cff6e');
    ctx.lineWidth = 2;
    ctx.beginPath();
    ctx.moveTo(cx-34,cy); ctx.lineTo(cx-12,cy); ctx.moveTo(cx+12,cy); ctx.lineTo(cx+34,cy);
    ctx.moveTo(cx,cy-26); ctx.lineTo(cx,cy-10); ctx.moveTo(cx,cy+10); ctx.lineTo(cx,cy+26);
    ctx.stroke();
    if (locked) ctx.strokeRect(cx-20, cy-20, 40, 40);

    // Thickened Elite-style tilted radar plate (no stalks, subtle ground cover markers!)
    const rx=512, ry=84, radX=116, radY=45, thick=11;
    if (isHiRes) {
      ctx.fillStyle = 'rgba(0,0,0,0.34)';
      ctx.beginPath(); ctx.ellipse(rx, ry+thick+7, radX+8, radY+5, 0, 0, Math.PI*2); ctx.fill();
      const grad = ctx.createLinearGradient(rx-radX-6, ry, rx+radX+6, ry);
      grad.addColorStop(0,'#241c19'); grad.addColorStop(0.32,'#5c402e'); grad.addColorStop(0.68,'#332621'); grad.addColorStop(1,'#171212');
      ctx.fillStyle = grad;
      ctx.beginPath(); ctx.ellipse(rx, ry+thick, radX+6, radY+4.5, 0, 0, Math.PI*2); ctx.fill();
      ctx.fillStyle = '#2e211c';
      ctx.beginPath(); ctx.ellipse(rx, ry, radX+6, radY+4.5, 0, 0, Math.PI*2); ctx.fill();
      ctx.fillStyle = 'rgba(8,13,18,0.88)';
      ctx.beginPath(); ctx.ellipse(rx, ry, radX, radY, 0, 0, Math.PI*2); ctx.fill();
      ctx.strokeStyle = 'rgba(250,153,61,0.9)'; ctx.lineWidth = 2.2;
      ctx.beginPath(); ctx.ellipse(rx, ry, radX, radY, 0, 0, Math.PI*2); ctx.stroke();
    } else {
      ctx.strokeStyle = '#961c18'; ctx.lineWidth = 2;
      ctx.beginPath(); ctx.ellipse(rx, ry+thick, radX, radY, 0, 0, Math.PI); ctx.stroke();
      ctx.beginPath(); ctx.moveTo(rx-radX,ry); ctx.lineTo(rx-radX,ry+thick); ctx.moveTo(rx+radX,ry); ctx.lineTo(rx+radX,ry+thick); ctx.stroke();
      ctx.fillStyle = '#000'; ctx.beginPath(); ctx.ellipse(rx, ry, radX, radY, 0, 0, Math.PI*2); ctx.fill();
      ctx.strokeStyle = '#ff3a34'; ctx.beginPath(); ctx.ellipse(rx, ry, radX, radY, 0, 0, Math.PI*2); ctx.stroke();
    }
    ctx.strokeStyle = isHiRes ? 'rgba(250,148,56,0.24)' : '#961c18'; ctx.lineWidth = 1;
    for (const f of [0.35, 0.68]) { ctx.beginPath(); ctx.ellipse(rx, ry, radX*f, radY*f, 0, 0, Math.PI*2); ctx.stroke(); }
    ctx.beginPath(); ctx.moveTo(rx-radX,ry); ctx.lineTo(rx+radX,ry); ctx.moveTo(rx,ry-radY); ctx.lineTo(rx,ry+radY); ctx.stroke();

    // Subtle ground cover markers
    for (const o of sim.world.obstacles) {
      const dx=o.x-sim.player.x, dz=o.z-sim.player.z;
      const oxN=(dx*sim.player.rightX+dz*sim.player.rightZ)/RADAR_RANGE, ozN=(dx*sim.player.fwdX+dz*sim.player.fwdZ)/RADAR_RANGE;
      if (Math.hypot(oxN, ozN) >= 0.88) continue;
      const ox = rx + oxN*(radX-8), oy = ry - ozN*(radY-5);
      ctx.fillStyle = isHiRes ? 'rgba(158,148,132,0.30)' : '#0e6028';
      if (o.kind === 'pyramid') { ctx.beginPath(); ctx.moveTo(ox,oy-3.2); ctx.lineTo(ox-3.6,oy+2); ctx.lineTo(ox+3.6,oy+2); ctx.closePath(); ctx.fill(); }
      else ctx.fillRect(ox-3.4, oy-2.2, 6.8, 4.4);
    }
    // FOV wedge + sweep arm
    ctx.strokeStyle = isHiRes ? 'rgba(255,168,66,0.42)' : '#961c18';
    ctx.beginPath(); ctx.moveTo(rx,ry); ctx.lineTo(rx-radX*0.52,ry-radY*0.85); ctx.moveTo(rx,ry); ctx.lineTo(rx+radX*0.52,ry-radY*0.85); ctx.stroke();
    ctx.strokeStyle = isHiRes ? 'rgba(255,199,97,0.92)' : '#ff3a34'; ctx.lineWidth = 1.8;
    ctx.beginPath(); ctx.moveTo(rx,ry); ctx.lineTo(rx+Math.sin(sim.radarAngle)*(radX-3), ry-Math.cos(sim.radarAngle)*(radY-2)); ctx.stroke();
    ctx.fillStyle = '#fff'; ctx.beginPath(); ctx.moveTo(rx,ry-5); ctx.lineTo(rx-4,ry+3); ctx.lineTo(rx+4,ry+3); ctx.closePath(); ctx.fill();

    // Flat enemy blips (distinct shapes & colours, no stalks)
    for (const e of sim.enemies) {
      if (!e.alive) continue;
      const dx=e.x-sim.player.x, dz=e.z-sim.player.z;
      const bxN=(dx*sim.player.rightX+dz*sim.player.rightZ)/RADAR_RANGE, bzN=(dx*sim.player.fwdX+dz*sim.player.fwdZ)/RADAR_RANGE;
      const d=Math.hypot(bxN,bzN), sc=d>0.9?0.9/d:1;
      const bx = rx+bxN*sc*(radX-10), by = ry-bzN*sc*(radY-6);
      ctx.fillStyle = e.kind==='supertank'?'#ff4024':e.kind==='missile'?'#ff7a14':e.kind==='saucer'?(isHiRes?'#73ebff':'#ebffe1'):(isHiRes?'#ffc738':'#ff3a34');
      if (e.kind==='saucer') { ctx.beginPath(); ctx.ellipse(bx,by,6.5,3.2,0,0,Math.PI*2); ctx.fill(); }
      else if (e.kind==='missile') { ctx.beginPath(); ctx.moveTo(bx,by-5); ctx.lineTo(bx-5,by); ctx.lineTo(bx,by+5); ctx.lineTo(bx+5,by); ctx.closePath(); ctx.fill(); }
      else ctx.fillRect(bx-4.5, by-3.5, 9, 7);
    }

    // Score & High pills
    if (isHiRes) { ctx.fillStyle = 'rgba(8,10,15,0.56)'; ctx.fillRect(20, 28, 158, 68); ctx.fillRect(846, 28, 158, 68); }
    ctx.textBaseline = 'top';
    ctx.font = '700 15px "Menlo", monospace';
    ctx.fillStyle = isHiRes ? '#ffa638' : '#3cff6e'; ctx.textAlign = 'left'; ctx.fillText('SCORE', 34, 38);
    ctx.fillStyle = isHiRes ? '#ffa638' : '#ff3a34'; ctx.textAlign = 'right'; ctx.fillText('HIGH', 990, 38);
    ctx.font = '700 32px "Menlo", monospace';
    ctx.fillStyle = isHiRes ? '#faf0d2' : '#3cff6e'; ctx.textAlign = 'left'; ctx.fillText(String(sim.score).padStart(6,'0'), 34, 58);
    ctx.fillStyle = isHiRes ? '#faf0d2' : '#ff3a34'; ctx.textAlign = 'right'; ctx.fillText(String(sim.highScore).padStart(6,'0'), 990, 58);

    // Detailed tank lives icons (no redundant Modern/Classic label!)
    if (sim.lives > 0) {
      if (isHiRes) { ctx.fillStyle = 'rgba(8,10,15,0.56)'; ctx.fillRect(20, 710, sim.lives*56+18, 40); }
      for (let i=0; i<sim.lives; i++) {
        if (isHiRes) drawTankIconHiRes(ctx, 32+i*56, 716);
        else {
          const lx = 30+i*62, ly = 740;
          ctx.strokeStyle = '#3cff6e'; ctx.lineWidth = 2;
          ctx.beginPath();
          ctx.moveTo(lx+2,ly); ctx.lineTo(lx+42,ly); ctx.lineTo(lx+44,ly-6); ctx.lineTo(lx,ly-6); ctx.closePath();
          ctx.moveTo(lx+4,ly-6); ctx.lineTo(lx+10,ly-12); ctx.lineTo(lx+34,ly-12); ctx.lineTo(lx+40,ly-6);
          ctx.moveTo(lx+14,ly-12); ctx.lineTo(lx+17,ly-19); ctx.lineTo(lx+29,ly-19); ctx.lineTo(lx+32,ly-12);
          ctx.moveTo(lx+30,ly-15.5); ctx.lineTo(lx+49,ly-15.5);
          ctx.stroke();
        }
      }
    }

    // Status banner & Incoming alert
    ctx.textAlign = 'center';
    if (sim.statusTimer > 0 && sim.statusMsg && sim.mode === 'playing') {
      ctx.fillStyle = isHiRes ? 'rgba(8,10,15,0.6)' : '#000'; ctx.fillRect(382, 158, 260, 32);
      ctx.font = '700 20px "Menlo", monospace'; ctx.fillStyle = '#ffa638'; ctx.fillText(sim.statusMsg, 512, 165);
    }
    const threat = sim.incomingBearing;
    if (threat != null && sim.mode === 'playing' && (sim.time*8)%1 < 0.65) {
      const msg = threat < -0.25 ? '<<< INCOMING' : threat > 0.25 ? 'INCOMING >>>' : 'INCOMING';
      ctx.fillStyle = 'rgba(36,5,5,0.72)'; ctx.fillRect(412, 198, 200, 32);
      ctx.font = '700 18px "Menlo", monospace'; ctx.fillStyle = '#ff3d24'; ctx.fillText(msg, 512, 205);
    }

    if (sim.mode === 'paused') {
      ctx.fillStyle = 'rgba(0,0,0,0.6)'; ctx.fillRect(342, 330, 340, 82);
      ctx.font = '700 44px "Menlo", monospace'; ctx.fillStyle = isHiRes ? '#faf0d2' : '#ff3a34'; ctx.fillText('PAUSED', 512, 350);
    } else if (sim.mode === 'enteringInitials') {
      ctx.fillStyle = 'rgba(5,8,12,0.86)'; ctx.fillRect(252, 280, 520, 196);
      ctx.font = '700 28px "Menlo", monospace'; ctx.fillStyle = '#ffa638'; ctx.fillText('NEW HIGH SCORE!', 512, 304);
      ctx.font = '700 50px "Menlo", monospace'; ctx.fillStyle = '#faf0d2'; ctx.fillText(sim.pendingInitials.padEnd(4, '_'), 512, 354);
      ctx.font = '700 16px "Menlo", monospace'; ctx.fillText('TYPE INITIALS AND PRESS RETURN', 512, 428);
    } else if (sim.mode === 'gameOver') {
      ctx.fillStyle = 'rgba(0,0,0,0.7)'; ctx.fillRect(262, 310, 500, 132);
      ctx.font = '700 46px "Menlo", monospace'; ctx.fillStyle = '#ff5933'; ctx.fillText('GAME OVER', 512, 334);
      ctx.font = '700 18px "Menlo", monospace'; ctx.fillStyle = isHiRes ? '#faf0d2' : '#3cff6e'; ctx.fillText('PRESS SPACE OR F1 TO PLAY AGAIN', 512, 396);
    }
    return;
  }

  // Title & info pages
  if (sim.mode === 'title') {
    if (isHiRes) { ctx.fillStyle = 'rgba(0,0,0,0.34)'; ctx.fillRect(0, 0, W, H); }
    const panel = (y, w, h) => { ctx.fillStyle = isHiRes ? 'rgba(10,12,16,0.72)' : '#000'; ctx.fillRect(512-w/2, y, w, h); };
    ctx.textAlign = 'center'; ctx.textBaseline = 'middle';
    panel(68, 410, 28); ctx.font = '700 13px "Menlo", monospace'; ctx.fillStyle = '#fff'; ctx.fillText('BBC MICRO SPIRIT · WEB EDITION V1.0', 512, 82);
    if (isHiRes) {
      const g = ctx.createLinearGradient(0, 150, 0, 250); g.addColorStop(0,'#ffeb9e'); g.addColorStop(0.55,'#fa8a29'); g.addColorStop(1,'#b82e14');
      ctx.font = '900 104px "Avenir Next Condensed", Impact, sans-serif';
      ctx.lineWidth = 10; ctx.strokeStyle = '#090709'; ctx.strokeText('TANK BATTLE', 512, 206);
      ctx.fillStyle = g; ctx.fillText('TANK BATTLE', 512, 206);
    } else {
      ctx.font = '700 84px "Menlo", monospace'; ctx.fillStyle = '#3cff6e'; ctx.fillText('TANK BATTLE', 512, 206);
    }
    panel(282, 420, 34); ctx.font = '700 17px "Menlo", monospace'; ctx.fillStyle = isHiRes ? '#40d96b' : '#3cff6e'; ctx.fillText('HOLD THE BASIN. OUTFLANK THE ARMOR.', 512, 299);
    const bright = (sim.time % 0.9) < 0.56;
    panel(496, padConnected ? 450 : 390, 40);
    ctx.font = '700 22px "Menlo", monospace'; ctx.fillStyle = bright ? '#ffbe20' : '#6b5212';
    ctx.fillText(padConnected ? 'PRESS SPACE, F1 OR A TO PLAY' : 'PRESS SPACE OR F1 TO PLAY', 512, 516);
    panel(572, 340, 96);
    sim.highScores.slice(0, 3).forEach((r, i) => {
      const yy = 594 + i * 26;
      ctx.textAlign = 'left'; ctx.font = '700 18px "Menlo", monospace';
      ctx.fillStyle = '#40d96b'; ctx.fillText(`${i+1}.`, 362, yy);
      ctx.fillStyle = '#fff'; ctx.fillText(r.name, 402, yy);
      ctx.textAlign = 'right'; ctx.fillText(String(r.score).padStart(6,'0'), 662, yy);
    });
    panel(694, 420, 28); ctx.textAlign = 'center'; ctx.font = '700 13px "Menlo", monospace'; ctx.fillStyle = '#fff';
    ctx.fillText('F5 HIGH SCORES · F6 CONTROLS · F7 BRIEFING', 512, 708);
    return;
  }

  // Info pages (F5 / F6 / F7)
  ctx.fillStyle = isHiRes ? 'rgba(0,0,0,0.86)' : '#000'; ctx.fillRect(0, 0, W, H);
  ctx.textAlign = 'center'; ctx.textBaseline = 'middle';
  ctx.font = '700 32px "Menlo", monospace'; ctx.fillStyle = '#ffbe20';
  const title = sim.mode === 'highScores' ? 'HIGH SCORES' : sim.mode === 'controls' ? 'CONTROLS' : 'BRIEFING';
  ctx.fillText(title, 512, 78);
  const rows = sim.mode === 'highScores'
    ? sim.highScores.map((e,i) => [`${i+1}. ${e.name}`, `${String(e.score).padStart(6,'0')}  (${String(e.kills).padStart(2,' ')} ${e.kills===1?'KILL ':'KILLS'})`])
    : sim.mode === 'controls'
    ? [
        ['MODERN DRIVE (F9)', 'W/S (↑/↓) · A/D (←/→) · L-STICK'],
        ['CLASSIC TREADS (F9)', 'A/Z & K/M · TWIN STICKS'],
        ['REVERSE BOTH TRACKS', 'L2 / LT (CONTROLLER)'],
        ['FIRE CANNON', 'SPACE / RETURN · A / R2 / R1'],
        ['DISPLAY / AUDIO', 'F12 HI-RES · F3 SOUND · F4 MUSIC'],
        ['CONTROLLER', padConnected ? 'JOYSTICK CONNECTED' : 'KEYS (NO CONTROLLER)'],
      ]
    : [
        ['ENEMY TANK', '1,000 PTS'],
        ['GUIDED MISSILE', '2,000 PTS'],
        ['SUPERTANK', '3,000 PTS'],
        ['BONUS FLYING SAUCER', '5,000 PTS'],
        ['EXTRA TANK', 'EVERY 15,000 PTS (MAX 5)'],
      ];
  rows.forEach(([l, r], i) => {
    const yy = 180 + i * 44;
    ctx.font = '700 18px "Menlo", monospace';
    ctx.textAlign = 'left'; ctx.fillStyle = '#fff'; ctx.fillText(l, 152, yy);
    ctx.textAlign = 'right'; ctx.fillStyle = '#ffbe20'; ctx.fillText(r, 872, yy);
  });
  ctx.textAlign = 'center'; ctx.font = '700 14px "Menlo", monospace'; ctx.fillStyle = '#fff';
  ctx.fillText('PRESS F11 OR ESC FOR TITLE', 512, 710);
}

// --- Bootstrap ---
const glCanvas = document.getElementById('gl-canvas');
const hudCanvas = document.getElementById('hud-canvas');
const hudCtx = hudCanvas.getContext('2d');
const stripEl = document.getElementById('fkey-strip');

const sim = new TankSim();
const audio = new SynthAudio();
const glWorld = new WebGLWorld(glCanvas, sim.world);

let isHiRes = localStorage.getItem(HIRES_KEY) === '1';
let soundOn = true, musicOn = true, usePad = false;
const keys = new Set(), ignored = new Set();
let steerHold = 0, fireQueued = false, prevPadA = false, prevPadStart = false, lastPadPresent = false;

function hasGamepad() {
  const list = navigator.getGamepads ? navigator.getGamepads() : [];
  return [...list].some(Boolean);
}

function dropStartKeys() {
  ignored.add('Space'); ignored.add('Enter'); fireQueued = false;
}

function startGame() {
  audio.unlock(); dropStartKeys(); sim.startGame();
}

function pressKey(n) {
  audio.unlock();
  switch (n) {
    case 1: if (sim.mode === 'paused') sim.mode = 'playing'; else if (sim.mode !== 'playing') startGame(); break;
    case 2: if (sim.isActive) sim.mode = sim.mode === 'paused' ? 'playing' : 'paused'; break;
    case 3: soundOn = !soundOn; break;
    case 4: musicOn = !musicOn; break;
    case 5: if (!sim.isActive) sim.mode = sim.mode === 'highScores' ? 'title' : 'highScores'; break;
    case 6: if (!sim.isActive) sim.mode = sim.mode === 'controls' ? 'title' : 'controls'; break;
    case 7: if (!sim.isActive) sim.mode = sim.mode === 'briefing' ? 'title' : 'briefing'; break;
    case 8: if (hasGamepad()) usePad = !usePad; else usePad = false; break;
    case 9: sim.driveMode = sim.driveMode === 'modern' ? 'classic' : 'modern'; break;
    case 10: if (!document.fullscreenElement) document.documentElement.requestFullscreen?.(); else document.exitFullscreen?.(); break;
    case 11: sim.mode = 'title'; sim.setupTitle(); break;
    case 12: isHiRes = !isHiRes; try { localStorage.setItem(HIRES_KEY, isHiRes ? '1' : '0'); } catch {} break;
  }
  renderStrip();
}

function renderStrip() {
  const infoOK = !sim.isActive;
  const padOK = hasGamepad();
  const defs = [
    ['F1', sim.mode==='playing'?'PLAYING':sim.mode==='paused'?'RESUME':'PLAY', '', sim.mode==='playing'?'on':''],
    ['F2', 'PAUSE', '', sim.mode==='paused'?'on':sim.mode==='playing'?'':'dim'],
    ['F3', 'SOUND', soundOn?'ON':'OFF', soundOn?'on':''],
    ['F4', 'MUSIC', musicOn?'ON':'OFF', musicOn?'on':''],
    ['F5', 'HI-SCORES', '', sim.mode==='highScores'?'on':infoOK?'':'dim'],
    ['F6', 'CONTROLS', '', sim.mode==='controls'?'on':infoOK?'':'dim'],
    ['F7', 'BRIEFING', '', sim.mode==='briefing'?'on':infoOK?'':'dim'],
    ['F8', 'CONTROL', (usePad && padOK)?'JOYSTICK':'KEYS', (usePad && padOK)?'on':padOK?'':'dim'],
    ['F9', 'DRIVE', sim.driveMode.toUpperCase(), ''],
    ['F10', 'FULLSCRN', '', ''],
    ['F11', sim.isActive?'END GAME':'TITLE', sim.isActive?'TITLE':'', sim.isActive?'':'dim'],
    ['F12', 'HI-RES', isHiRes?'ON':'BBC', isHiRes?'on':''],
  ];
  stripEl.innerHTML = '';
  defs.forEach(([lbl, ttl, sts, cls], i) => {
    const b = document.createElement('button');
    b.className = 'fkey ' + cls;
    b.innerHTML = `<span class="lbl">${lbl}</span><span class="ttl">${ttl}</span>${sts ? `<span class="sts">${sts}</span>` : ''}`;
    b.onclick = () => pressKey(i + 1);
    stripEl.appendChild(b);
  });
}

addEventListener('keydown', e => {
  audio.unlock();
  if (sim.mode === 'enteringInitials') {
    if (e.code === 'Enter') { sim.submitInitials(sim.pendingInitials); renderStrip(); return; }
    if (e.code === 'Backspace') { sim.pendingInitials = sim.pendingInitials.slice(0, -1); return; }
    if (e.key.length === 1 && /^[a-zA-Z0-9]$/.test(e.key) && sim.pendingInitials.length < 4) sim.pendingInitials += e.key.toUpperCase();
    return;
  }
  if (e.repeat) return;
  if (e.code.startsWith('F') && /^F([1-9]|1[0-2])$/.test(e.code)) { e.preventDefault(); pressKey(parseInt(e.code.slice(1), 10)); return; }
  if (['Space','ArrowUp','ArrowDown','ArrowLeft','ArrowRight'].includes(e.code)) e.preventDefault();
  if (e.code === 'Escape') { pressKey(sim.isActive ? 2 : 11); return; }
  if ((sim.mode === 'title' || sim.mode === 'gameOver') && (e.code === 'Space' || e.code === 'Enter')) {
    keys.add(e.code); startGame(); renderStrip(); return;
  }
  keys.add(e.code);
  if ((e.code === 'Space' || e.code === 'Enter') && !ignored.has(e.code)) fireQueued = true;
});

addEventListener('keyup', e => { keys.delete(e.code); ignored.delete(e.code); });
addEventListener('blur', () => { keys.clear(); if (sim.mode === 'playing') { sim.mode = 'paused'; renderStrip(); } });
addEventListener('pointerdown', () => audio.unlock(), { once: true });

function sampleInput(dt) {
  const down = c => keys.has(c) && !ignored.has(c);
  const out = { throttle: 0, steer: 0, leftTread: 0, rightTread: 0, fire: false };
  if (down('KeyW') || down('ArrowUp')) out.throttle += 1;
  if (down('KeyS') || down('ArrowDown')) out.throttle -= 1;
  let rs = 0;
  if (down('KeyD') || down('ArrowRight')) rs += 1;
  if (down('KeyA') || down('ArrowLeft')) rs -= 1;
  if (rs !== 0) { steerHold = Math.min(1, steerHold + dt); const t = Math.min(1, steerHold / 0.36); out.steer = rs * (0.28 + 0.72*t*t); }
  else steerHold = 0;
  if (down('KeyA') || down('KeyW') || down('ArrowUp')) out.leftTread += 1;
  if (down('KeyZ') || down('KeyS') || down('ArrowDown')) out.leftTread -= 1;
  if (down('KeyK')) out.rightTread += 1;
  if (down('KeyM')) out.rightTread -= 1;
  if (fireQueued || down('Space')) { out.fire = true; fireQueued = false; }

  const pad = [...(navigator.getGamepads?.() || [])].find(Boolean);
  if (pad && usePad) {
    const ly = precisionCurve(-(pad.axes[1]||0), 0.09, 1.5);
    const lx = precisionCurve(pad.axes[0]||0, 0.08, 2.4);
    const lt2 = precisionCurve(-(pad.axes[1]||0), 0.08, 2.2);
    const rt2 = precisionCurve(-(pad.axes[3]||0), 0.08, 2.2);
    if (Math.abs(ly) > 0 || Math.abs(lx) > 0) { out.throttle = ly; out.steer = lx; }
    if (Math.abs(lt2) > 0 || Math.abs(rt2) > 0) { out.leftTread = lt2; out.rightTread = rt2; }
    if (pad.buttons[12]?.pressed) { out.throttle=1; out.leftTread=1; out.rightTread=1; }
    if (pad.buttons[13]?.pressed) { out.throttle=-1; out.leftTread=-1; out.rightTread=-1; }
    if (pad.buttons[14]?.pressed) { out.steer=-1; out.leftTread=-1; out.rightTread=1; }
    if (pad.buttons[15]?.pressed) { out.steer=1; out.leftTread=1; out.rightTread=-1; }
    const l2 = pad.buttons[6]?.value || 0;
    if (l2 > 0.35) { out.throttle = -l2; out.leftTread = -l2; out.rightTread = -l2; }
    if (pad.buttons[0]?.pressed || (pad.buttons[7]?.value||0) > 0.35 || pad.buttons[5]?.pressed) out.fire = true;
  }
  return out;
}

renderStrip();
let last = performance.now(), acc = 0, lastMode = sim.mode, lastLives = sim.lives;
function frame(now) {
  const dt = Math.min(0.05, Math.max(0, (now - last) / 1000));
  last = now;

  // Gamepad connect/disconnect & start/pause edges
  const pad = [...(navigator.getGamepads?.() || [])].find(Boolean);
  const padNow = Boolean(pad);
  if (lastPadPresent && !padNow && sim.mode === 'playing' && usePad) { sim.mode = 'paused'; renderStrip(); }
  if (padNow !== lastPadPresent) { lastPadPresent = padNow; if (padNow) usePad = true; renderStrip(); }
  if (pad) {
    const a = !!pad.buttons[0]?.pressed, st = !!pad.buttons[9]?.pressed;
    if (st && !prevPadStart && sim.isActive) pressKey(2);
    if (a && !prevPadA && (sim.mode==='title'||sim.mode==='gameOver')) { startGame(); renderStrip(); }
    prevPadA = a; prevPadStart = st;
  }

  acc += dt;
  const inp = sim.mode === 'playing' ? sampleInput(dt) : { throttle:0, steer:0, leftTread:0, rightTread:0, fire:false };
  while (acc >= FIXED_DT) { sim.step(FIXED_DT, inp); acc -= FIXED_DT; }

  while (sim.soundQueue.length) audio.trigger(sim.soundQueue.shift());
  const emitters = { missileActive: false, missilePan: 0, missileDist: 100, missileApproach: 0, saucerActive: false, saucerPan: 0, saucerDist: 100 };
  for (const e of sim.enemies) {
    if (!e.alive) continue;
    const sp = sim.spatial(e.x, e.z);
    if (e.kind === 'missile') {
      emitters.missileActive = true; emitters.missilePan = sp.pan; emitters.missileDist = sp.dist;
      emitters.missileApproach = ((sim.player.x-e.x)*Math.sin(e.heading)+(sim.player.z-e.z)*Math.cos(e.heading))/Math.max(sp.dist,0.1);
    } else if (e.kind === 'saucer') { emitters.saucerActive = true; emitters.saucerPan = sp.pan; emitters.saucerDist = sp.dist; }
  }
  audio.update(dt, { isHiRes, soundOn, musicOn, playing: sim.mode === 'playing', throttle: Math.min(1, Math.abs(sim.player.speed)/20.5), turn: Math.min(1, Math.abs(sim.player.turnRate)/1.42), emitters, time: sim.time });

  if (isHiRes && glWorld.ready) {
    glCanvas.style.display = 'block';
    glWorld.render(sim);
  } else {
    glCanvas.style.display = 'none';
  }
  drawHUD(hudCtx, sim, isHiRes && glWorld.ready, padNow && usePad);

  if (sim.mode !== lastMode || sim.lives !== lastLives) { lastMode = sim.mode; lastLives = sim.lives; renderStrip(); }
  requestAnimationFrame(frame);
}
requestAnimationFrame(frame);
