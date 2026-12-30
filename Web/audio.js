// 100% scratch-synthesised dual-mode Web Audio engine for Tank Battle Web.
// Zero recorded samples. Classic BBC = SN76489-style square + noise.
// Hi-Res = zero square waves (multi-harmonic diesel, FM cannon clang, canyon echo, Doppler missile).

export class SynthAudio {
  constructor() {
    this.ctx = null;
    this.master = null;
    this.canyonSend = null;
    this.noiseBuf = null;
    this.isHiRes = false;
    this.soundOn = true;
    this.musicOn = true;
    this.playing = false;

    // Continuous nodes
    this.engOsc1 = null;
    this.engOsc2 = null;
    this.engGain = null;
    this.engFilter = null;

    this.windSrc = null;
    this.windGain = null;
    this.droneOsc = null;
    this.droneGain = null;

    this.missileOsc = null;
    this.missilePan = null;
    this.missileGain = null;

    this.saucerOsc = null;
    this.saucerPan = null;
    this.saucerGain = null;

    this.arpTimer = 0;
    this.arpStep = 0;
  }

  unlock() {
    if (this.ctx) {
      if (this.ctx.state === 'suspended') this.ctx.resume().catch(() => {});
      return;
    }
    const AC = window.AudioContext || window.webkitAudioContext;
    if (!AC) return;
    this.ctx = new AC();
    const ctx = this.ctx;

    this.master = ctx.createGain();
    this.master.gain.value = 0.55;
    const comp = ctx.createDynamicsCompressor();
    this.master.connect(comp);
    comp.connect(ctx.destination);

    // Multi-tap darkened stereo canyon reflection network (Hi-Res).
    this.canyonSend = ctx.createGain();
    this.canyonSend.gain.value = 0.36;
    const d1 = ctx.createDelay(1.0); d1.delayTime.value = 0.14;
    const d2 = ctx.createDelay(1.0); d2.delayTime.value = 0.29;
    const lp = ctx.createBiquadFilter(); lp.type = 'lowpass'; lp.frequency.value = 1800;
    const fb = ctx.createGain(); fb.gain.value = 0.34;
    const panL = ctx.createStereoPanner(); panL.pan.value = -0.65;
    const panR = ctx.createStereoPanner(); panR.pan.value = 0.65;
    this.canyonSend.connect(d1);
    this.canyonSend.connect(d2);
    d1.connect(lp); d2.connect(lp);
    lp.connect(fb); fb.connect(d1);
    d1.connect(panL); panL.connect(this.master);
    d2.connect(panR); panR.connect(this.master);

    // Shared 2s white noise buffer
    const len = ctx.sampleRate * 2;
    this.noiseBuf = ctx.createBuffer(1, len, ctx.sampleRate);
    const ch = this.noiseBuf.getChannelData(0);
    for (let i = 0; i < len; i++) ch[i] = Math.random() * 2 - 1;

    // Continuous tank engine
    this.engOsc1 = ctx.createOscillator();
    this.engOsc2 = ctx.createOscillator();
    this.engFilter = ctx.createBiquadFilter();
    this.engFilter.type = 'lowpass';
    this.engFilter.frequency.value = 260;
    this.engGain = ctx.createGain();
    this.engGain.gain.value = 0;
    this.engOsc1.connect(this.engFilter);
    this.engOsc2.connect(this.engFilter);
    this.engFilter.connect(this.engGain);
    this.engGain.connect(this.master);
    this.engOsc1.start();
    this.engOsc2.start();

    // Dusk wind + drone
    this.windSrc = ctx.createBufferSource();
    this.windSrc.buffer = this.noiseBuf;
    this.windSrc.loop = true;
    const wlp = ctx.createBiquadFilter(); wlp.type = 'lowpass'; wlp.frequency.value = 260;
    this.windGain = ctx.createGain(); this.windGain.gain.value = 0;
    this.windSrc.connect(wlp); wlp.connect(this.windGain); this.windGain.connect(this.master);
    this.windSrc.start();

    this.droneOsc = ctx.createOscillator();
    this.droneOsc.type = 'sine';
    this.droneOsc.frequency.value = 55;
    this.droneGain = ctx.createGain(); this.droneGain.gain.value = 0;
    this.droneOsc.connect(this.droneGain); this.droneGain.connect(this.master);
    this.droneOsc.start();

    // Continuous spatial missile emitter
    this.missileOsc = ctx.createOscillator();
    this.missilePan = ctx.createStereoPanner();
    this.missileGain = ctx.createGain(); this.missileGain.gain.value = 0;
    this.missileOsc.connect(this.missileGain); this.missileGain.connect(this.missilePan); this.missilePan.connect(this.master);
    this.missileOsc.start();

    // Continuous spatial saucer emitter
    this.saucerOsc = ctx.createOscillator();
    this.saucerPan = ctx.createStereoPanner();
    this.saucerGain = ctx.createGain(); this.saucerGain.gain.value = 0;
    this.saucerOsc.connect(this.saucerGain); this.saucerGain.connect(this.saucerPan); this.saucerPan.connect(this.master);
    this.saucerOsc.start();
  }

  update(dt, { isHiRes, soundOn, musicOn, playing, throttle, turn, emitters, time }) {
    this.isHiRes = isHiRes;
    this.soundOn = soundOn;
    this.musicOn = musicOn;
    this.playing = playing;
    if (!this.ctx || this.ctx.state !== 'running') return;
    const now = this.ctx.currentTime;

    // Tank engine
    const load = Math.min(1, throttle + turn * 0.5);
    if (soundOn && playing) {
      if (isHiRes) {
        this.engOsc1.type = 'sawtooth';
        this.engOsc2.type = 'triangle';
        this.engOsc1.frequency.setTargetAtTime(34 + load * 44, now, 0.06);
        this.engOsc2.frequency.setTargetAtTime(17 + load * 22, now, 0.06);
        this.engFilter.frequency.setTargetAtTime(180 + load * 220, now, 0.06);
        this.engGain.gain.setTargetAtTime(0.11 + load * 0.07, now, 0.06);
      } else {
        this.engOsc1.type = 'square';
        this.engOsc2.type = 'square';
        this.engOsc1.frequency.setTargetAtTime(42 + load * 36, now, 0.05);
        this.engOsc2.frequency.setTargetAtTime(21 + load * 18, now, 0.05);
        this.engFilter.frequency.setTargetAtTime(1400, now, 0.05);
        this.engGain.gain.setTargetAtTime(0.055 + load * 0.03, now, 0.05);
      }
    } else {
      this.engGain.gain.setTargetAtTime(0, now, 0.06);
    }

    // F4 Music / dusk wind atmosphere
    if (musicOn) {
      if (isHiRes) {
        this.windGain.gain.setTargetAtTime(playing ? 0.055 : 0.095, now, 0.25);
        this.droneGain.gain.setTargetAtTime(0.045, now, 0.25);
      } else {
        this.windGain.gain.setTargetAtTime(0, now, 0.1);
        this.droneGain.gain.setTargetAtTime(0, now, 0.1);
        if (!playing) {
          this.arpTimer += dt;
          if (this.arpTimer >= 0.24) {
            this.arpTimer -= 0.24;
            const notes = [110, 130.8, 164.8, 130.8, 98, 130.8, 146.8, 164.8];
            this._tone(notes[this.arpStep % 8], 0.18, 0.04, 'square', 0, false);
            this.arpStep++;
          }
        }
      }
    } else {
      this.windGain.gain.setTargetAtTime(0, now, 0.15);
      this.droneGain.gain.setTargetAtTime(0, now, 0.15);
    }

    // Spatial Doppler missile
    if (soundOn && playing && emitters.missileActive) {
      const att = 1 / (1 + Math.max(0, emitters.missileDist - 10) * 0.02);
      const dop = 1 + Math.max(-0.22, Math.min(0.28, emitters.missileApproach * 0.18));
      const prox = Math.max(0, 1 - emitters.missileDist / 110);
      this.missileOsc.type = isHiRes ? 'sawtooth' : 'square';
      this.missileOsc.frequency.setTargetAtTime((isHiRes ? 210 + prox * 150 : 185) * dop, now, 0.05);
      this.missilePan.pan.setTargetAtTime(emitters.missilePan, now, 0.05);
      this.missileGain.gain.setTargetAtTime((isHiRes ? 0.09 : 0.045) * att * (0.7 + 0.3 * Math.sin(time * 22)), now, 0.05);
    } else {
      this.missileGain.gain.setTargetAtTime(0, now, 0.08);
    }

    // Spatial saucer shimmer
    if (soundOn && playing && emitters.saucerActive) {
      const att = 1 / (1 + Math.max(0, emitters.saucerDist - 10) * 0.02);
      this.saucerOsc.type = isHiRes ? 'sine' : 'square';
      this.saucerOsc.frequency.setTargetAtTime((isHiRes ? 310 : 390) + Math.sin(time * 16) * (isHiRes ? 42 : 95), now, 0.04);
      this.saucerPan.pan.setTargetAtTime(emitters.saucerPan, now, 0.05);
      this.saucerGain.gain.setTargetAtTime((isHiRes ? 0.085 : 0.036) * att, now, 0.06);
    } else {
      this.saucerGain.gain.setTargetAtTime(0, now, 0.08);
    }
  }

  _dest(pan, useReverb) {
    const ctx = this.ctx;
    const p = ctx.createStereoPanner();
    p.pan.value = Math.max(-1, Math.min(1, pan || 0));
    p.connect(this.master);
    if (useReverb && this.isHiRes && this.canyonSend) p.connect(this.canyonSend);
    return p;
  }

  _tone(freq, dur, gain, type, pan = 0, useReverb = true, endFreq = null) {
    if (!this.ctx || this.ctx.state !== 'running') return;
    const ctx = this.ctx;
    const now = ctx.currentTime;
    const osc = ctx.createOscillator();
    osc.type = type;
    osc.frequency.setValueAtTime(freq, now);
    if (endFreq != null) osc.frequency.exponentialRampToValueAtTime(Math.max(20, endFreq), now + dur);
    const g = ctx.createGain();
    g.gain.setValueAtTime(gain, now);
    g.gain.exponentialRampToValueAtTime(0.0005, now + dur);
    osc.connect(g); g.connect(this._dest(pan, useReverb));
    osc.start(now); osc.stop(now + dur + 0.02);
  }

  _noise(dur, gain, cutoff, pan = 0, useReverb = true) {
    if (!this.ctx || this.ctx.state !== 'running' || !this.noiseBuf) return;
    const ctx = this.ctx;
    const now = ctx.currentTime;
    const src = ctx.createBufferSource();
    src.buffer = this.noiseBuf;
    const lp = ctx.createBiquadFilter();
    lp.type = 'lowpass';
    lp.frequency.setValueAtTime(cutoff, now);
    lp.frequency.exponentialRampToValueAtTime(Math.max(120, cutoff * 0.22), now + dur);
    const g = ctx.createGain();
    g.gain.setValueAtTime(gain, now);
    g.gain.exponentialRampToValueAtTime(0.0005, now + dur);
    src.connect(lp); lp.connect(g); g.connect(this._dest(pan, useReverb));
    src.start(now); src.stop(now + dur + 0.02);
  }

  trigger(ev) {
    if (!this.soundOn || !this.ctx || this.ctx.state !== 'running') return;
    const att = d => 1 / (1 + Math.max(0, (d || 0) - 10) * 0.02);
    const airCut = d => Math.max(550, 3800 / (1 + Math.max(0, (d || 0) - 15) * 0.035));
    const hi = this.isHiRes;

    switch (ev.type) {
      case 'playerCannon':
        if (hi) {
          this._tone(148, 0.45, 0.55, 'sine', 0, true, 28);
          this._tone(280, 0.14, 0.16, 'triangle', 0, false, 180);
          this._noise(0.55, 0.48, 2800, 0, true);
        } else {
          this._tone(320, 0.28, 0.25, 'square', 0, false, 58);
          this._noise(0.32, 0.24, 3400, 0, false);
        }
        break;
      case 'enemyCannon': {
        const g = att(ev.dist);
        if (hi) {
          this._tone(122, 0.40, 0.42 * g, 'sine', ev.pan, true, 26);
          this._noise(0.45, 0.36 * g, airCut(ev.dist), ev.pan, true);
        } else {
          this._tone(290, 0.22, 0.20 * g, 'square', ev.pan, false, 58);
        }
        break;
      }
      case 'telegraph': {
        const g = att(ev.dist);
        this._tone(hi ? 620 : 740, 0.20, 0.18 * g, hi ? 'sine' : 'square', ev.pan, false, hi ? 920 : 980);
        break;
      }
      case 'explosion': {
        const g = att(ev.dist) * (ev.big ? 0.58 : 0.32);
        const dur = hi ? (ev.big ? 1.4 : 0.65) : (ev.big ? 0.78 : 0.34);
        if (hi) {
          this._tone(ev.big ? 72 : 95, dur * 0.7, g * 0.75, 'sine', ev.pan, true, 22);
          this._noise(dur, g, airCut(ev.dist) * 0.85, ev.pan, true);
        } else {
          this._noise(dur, g * 0.75, 2200, ev.pan, false);
        }
        break;
      }
      case 'ricochet': {
        const g = att(ev.dist);
        this._tone(hi ? 1480 : 1120, hi ? 0.28 : 0.14, 0.18 * g, hi ? 'triangle' : 'square', ev.pan, false, 440);
        break;
      }
      case 'radar':
        this._tone(ev.alert ? (hi ? 1175 : 1320) : (hi ? 880 : 980), hi ? 0.18 : 0.08, ev.alert ? 0.10 : 0.07, hi ? 'sine' : 'square', 0, hi);
        break;
      case 'playerHit':
        if (hi) {
          this._tone(98, 0.65, 0.6, 'sine', 0, true, 24);
          this._noise(0.85, 0.52, 1600, 0, true);
        } else {
          this._tone(180, 0.55, 0.28, 'square', 0, false, 50);
          this._noise(0.65, 0.30, 1800, 0, false);
        }
        break;
      case 'extraLife':
        [523.25, 659.25, 783.99, 1046.5].forEach((f, i) => {
          setTimeout(() => this._tone(f, 0.22, 0.18, hi ? 'sine' : 'square', 0, hi), i * 110);
        });
        break;
      case 'start':
        [261.6, 329.6, 392].forEach((f, i) => {
          setTimeout(() => this._tone(f, 0.16, 0.15, hi ? 'sine' : 'square', 0, false), i * 90);
        });
        break;
      case 'alert':
        [392, 523.25].forEach((f, i) => {
          setTimeout(() => this._tone(f, 0.14, 0.13, hi ? 'triangle' : 'square', 0, false), i * 120);
        });
        break;
      case 'gameOver':
        [293.6, 261.6, 220, 174.6].forEach((f, i) => {
          setTimeout(() => this._tone(f, 0.32, 0.18, hi ? 'triangle' : 'square', 0, hi), i * 240);
        });
        break;
    }
  }
}
