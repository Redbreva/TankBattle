// WebGL2 3D PBR renderer for Tank Battle Web.
// Loads the exact AO-baked Blender `TankAssets.mesh` ("TNK1") exported for the macOS app.

function mat4Identity() {
  return new Float32Array([1,0,0,0, 0,1,0,0, 0,0,1,0, 0,0,0,1]);
}

function mat4Mul(a, b) {
  const o = new Float32Array(16);
  for (let c = 0; c < 4; c++) {
    for (let r = 0; r < 4; r++) {
      o[c*4+r] = a[r]*b[c*4] + a[4+r]*b[c*4+1] + a[8+r]*b[c*4+2] + a[12+r]*b[c*4+3];
    }
  }
  return o;
}

function mat4TRS(x, y, z, yaw, sx, sy, sz) {
  const c = Math.cos(yaw), s = Math.sin(yaw);
  return new Float32Array([
    c*sx, 0, -s*sx, 0,
    0, sy, 0, 0,
    s*sz, 0, c*sz, 0,
    x, y, z, 1,
  ]);
}

function mat4RotX(a) {
  const c = Math.cos(a), s = Math.sin(a);
  return new Float32Array([1,0,0,0, 0,c,s,0, 0,-s,c,0, 0,0,0,1]);
}

function vec3Norm(x, y, z) {
  const l = Math.hypot(x, y, z) || 1;
  return [x/l, y/l, z/l];
}

function vec3Cross(a, b) {
  return [a[1]*b[2]-a[2]*b[1], a[2]*b[0]-a[0]*b[2], a[0]*b[1]-a[1]*b[0]];
}

function vec3Dot(a, b) { return a[0]*b[0] + a[1]*b[1] + a[2]*b[2]; }

// Left-handed (+X right, +Y up, +Z forward) matching Swift/Metal math verbatim.
function mat4LookAt(eye, target, up) {
  const z = vec3Norm(target[0]-eye[0], target[1]-eye[1], target[2]-eye[2]);
  const x = vec3Norm(...vec3Cross(up, z));
  const y = vec3Cross(z, x);
  return new Float32Array([
    x[0], y[0], z[0], 0,
    x[1], y[1], z[1], 0,
    x[2], y[2], z[2], 0,
    -vec3Dot(x, eye), -vec3Dot(y, eye), -vec3Dot(z, eye), 1,
  ]);
}

function mat4Perspective(fovY, aspect, near, far) {
  const f = 1 / Math.tan(fovY * 0.5);
  // WebGL NDC z in [-1, 1]
  return new Float32Array([
    f / aspect, 0, 0, 0,
    0, f, 0, 0,
    0, 0, (far + near) / (far - near), 1,
    0, 0, (-2 * far * near) / (far - near), 0,
  ]);
}

function mat4Ortho(l, r, b, t, n, f) {
  return new Float32Array([
    2/(r-l), 0, 0, 0,
    0, 2/(t-b), 0, 0,
    0, 0, 2/(f-n), 0,
    -(r+l)/(r-l), -(t+b)/(t-b), -(f+n)/(f-n), 1,
  ]);
}

const SKY_VS = `#version 300 es
precision highp float;
out vec2 vUV;
void main() {
  vec2 pos[3] = vec2[](vec2(-1,-1), vec2(3,-1), vec2(-1,3));
  gl_Position = vec4(pos[gl_VertexID], 0.999, 1.0);
  vUV = pos[gl_VertexID] * 0.5 + 0.5;
}`;

const SKY_FS = `#version 300 es
precision highp float;
in vec2 vUV;
out vec4 fragColor;
uniform vec3 uCamFwd, uCamRight, uCamUp, uSunDir;
uniform float uAspect, uTime;

float hash21(vec2 p){ p=fract(p*vec2(123.34,456.21)); p+=dot(p,p+45.32); return fract(p.x*p.y); }
float vnoise(vec2 p){ vec2 i=floor(p),f=fract(p),u=f*f*(3.0-2.0*f); return mix(mix(hash21(i),hash21(i+vec2(1,0)),u.x),mix(hash21(i+vec2(0,1)),hash21(i+vec2(1,1)),u.x),u.y); }
float fbm(vec2 p){ float v=0.0,a=0.5; for(int i=0;i<4;i++){ v+=vnoise(p)*a; p=p*2.03+vec2(13.7,7.1); a*=0.5; } return v; }
vec3 aces(vec3 x){ return clamp((x*(2.51*x+0.03))/(x*(2.43*x+0.59)+0.14),0.0,1.0); }

void main() {
  vec2 ndc = vUV * 2.0 - 1.0;
  float th = 0.54;
  vec3 dir = normalize(uCamFwd + uCamRight*(ndc.x*th*uAspect) + uCamUp*(ndc.y*th));
  float elev = clamp(dir.y, -0.15, 1.0);
  float h = pow(1.0 - clamp(elev, 0.0, 1.0), 3.6);
  vec3 col = mix(vec3(0.032,0.058,0.165), vec3(0.20,0.11,0.16), pow(1.0-clamp(elev,0.0,1.0), 1.35));
  col = mix(col, vec3(0.96,0.38,0.14), h);
  if (dir.y > 0.025) {
    vec2 cuv = dir.xz / (dir.y + 0.16) * 1.45 + vec2(uTime*0.011, uTime*0.004);
    float c2 = smoothstep(0.45, 0.78, fbm(cuv));
    float sw = max(dot(dir, uSunDir), 0.0);
    col = mix(col, mix(vec3(0.14,0.09,0.13), vec3(1.45,0.64,0.26), pow(sw,2.0)*0.85+0.15), c2*smoothstep(0.025,0.22,dir.y)*0.6);
  }
  float sd = max(dot(dir, uSunDir), 0.0);
  col += vec3(1.25,0.58,0.22)*pow(sd,14.0)*0.58 + vec3(3.0,1.7,0.85)*pow(sd,220.0)*1.15 + vec3(5.0,3.6,2.1)*smoothstep(0.9985,0.9994,sd);
  vec3 vd = normalize(vec3(sin(0.32),0.19,cos(0.32)));
  col += vec3(1.3,0.28,0.06)*pow(max(dot(dir,vd),0.0),26.0)*0.58;
  fragColor = vec4(pow(aces(col), vec3(1.0/2.2)), 1.0);
}`;

const SHADOW_VS = `#version 300 es
precision highp float;
layout(location=0) in vec3 aPos;
uniform mat4 uLightVP, uModel;
void main() { gl_Position = uLightVP * uModel * vec4(aPos, 1.0); }`;

const SHADOW_FS = `#version 300 es
precision highp float;
void main() {}`;

const PBR_VS = `#version 300 es
precision highp float;
layout(location=0) in vec3 aPos;
layout(location=1) in vec3 aNorm;
layout(location=2) in vec3 aColor;
layout(location=3) in vec4 aMat; // rough, metal, emit, ao
uniform mat4 uViewProj, uLightVP, uModel;
out vec3 vWorldPos, vWorldNorm, vColor;
out vec4 vMat, vShadowPos;
void main() {
  vec4 wp = uModel * vec4(aPos, 1.0);
  gl_Position = uViewProj * wp;
  vWorldPos = wp.xyz;
  vWorldNorm = normalize(mat3(uModel) * aNorm);
  vColor = aColor;
  vMat = aMat;
  vShadowPos = uLightVP * wp;
}`;

const PBR_FS = `#version 300 es
precision highp float;
precision highp sampler2DShadow;
in vec3 vWorldPos, vWorldNorm, vColor;
in vec4 vMat, vShadowPos;
out vec4 fragColor;
uniform vec3 uCamPos, uSunDir, uFlashPos, uExpPos;
uniform float uFlash, uExp, uDetail, uEmitBoost, uFog;
uniform vec3 uTint;
uniform sampler2DShadow uShadowMap;

float hash21(vec2 p){ p=fract(p*vec2(123.34,456.21)); p+=dot(p,p+45.32); return fract(p.x*p.y); }
float vnoise(vec2 p){ vec2 i=floor(p),f=fract(p),u=f*f*(3.0-2.0*f); return mix(mix(hash21(i),hash21(i+vec2(1,0)),u.x),mix(hash21(i+vec2(0,1)),hash21(i+vec2(1,1)),u.x),u.y); }
float fbm(vec2 p){ float v=0.0,a=0.5; for(int i=0;i<4;i++){ v+=vnoise(p)*a; p=p*2.03+vec2(13.7,7.1); a*=0.5; } return v; }
vec3 aces(vec3 x){ return clamp((x*(2.51*x+0.03))/(x*(2.43*x+0.59)+0.14),0.0,1.0); }

float sampleShadow() {
  vec3 p = vShadowPos.xyz / max(vShadowPos.w, 0.0001) * 0.5 + 0.5;
  if (p.x < 0.01 || p.x > 0.99 || p.y < 0.01 || p.y > 0.99 || p.z > 1.0) return 1.0;
  float sum = 0.0;
  float tx = 1.0 / 2048.0;
  for (int y=-1; y<=1; y++) for (int x=-1; x<=1; x++) {
    sum += texture(uShadowMap, vec3(p.xy + vec2(x,y)*tx, p.z - 0.0028));
  }
  return sum / 9.0;
}

void main() {
  vec3 N = normalize(vWorldNorm);
  vec3 V = normalize(uCamPos - vWorldPos);
  vec3 L = normalize(uSunDir);
  vec3 H = normalize(V + L);

  vec3 albedo = vColor * uTint;
  float rough = clamp(vMat.x, 0.08, 0.98);
  float metallic = clamp(vMat.y, 0.0, 1.0);
  float emit = vMat.z + (vMat.z > 0.1 ? uEmitBoost : 0.0);
  float ao = clamp(vMat.w, 0.18, 1.0);
  int det = int(uDetail + 0.5);

  if (det == 2) {
    float macro = fbm(vWorldPos.xz * 0.025);
    float ripple = sin(vWorldPos.z * 0.95 + fbm(vWorldPos.xz * 0.14)*5.2)*0.5+0.5;
    float grit = fbm(vWorldPos.xz * 2.25);
    albedo *= mix(0.60, 1.24, macro*0.55 + ripple*0.25 + grit*0.20);
    albedo = mix(albedo, albedo*vec3(0.68,0.52,0.40), smoothstep(0.60,0.92,grit));
    rough = clamp(rough + (grit-0.5)*0.22, 0.65, 0.98);
    float nx = (vnoise(vWorldPos.xz*2.0+vec2(0.16,0.0)) - vnoise(vWorldPos.xz*2.0-vec2(0.16,0.0)))*0.44;
    float nz = (vnoise(vWorldPos.xz*2.0+vec2(0.0,0.16)) - vnoise(vWorldPos.xz*2.0-vec2(0.0,0.16)))*0.44;
    N = normalize(N + vec3(nx, 0.0, nz));
  } else if (det == 1) {
    float s = sin(vWorldPos.y*2.1 + fbm(vWorldPos.xz*0.35)*3.0)*0.5+0.5;
    float pit = fbm(vWorldPos.xz*0.55 + vWorldPos.y*0.4);
    albedo *= mix(0.66, 1.18, s*0.42 + pit*0.58);
  } else if (det == 0 && emit < 0.2) {
    float wear = fbm(vWorldPos.xz*2.1 + vWorldPos.y*2.5);
    float dust = smoothstep(0.58, 0.95, N.y)*0.20*(1.0-metallic*0.5);
    albedo = mix(albedo*mix(0.84,1.14,wear), vec3(0.46,0.35,0.25), dust);
  } else if (det == 3) {
    float r = fbm(vWorldPos.xz*0.018);
    albedo *= mix(0.62, 1.28, r);
    emit += smoothstep(56.0, 92.0, vWorldPos.y) * 1.45 * smoothstep(0.32, 0.78, r);
  }

  float NdotL = max(dot(N,L), 0.0);
  float NdotV = max(dot(N,V), 0.001);
  float NdotH = max(dot(N,H), 0.0);
  float HdotV = max(dot(H,V), 0.0);
  vec3 F0 = mix(vec3(0.04), albedo, metallic);
  float a = rough*rough, a2 = a*a;
  float denom = NdotH*NdotH*(a2-1.0)+1.0;
  float D = a2 / max(3.14159*denom*denom, 0.0001);
  float k = (rough+1.0)*(rough+1.0)*0.125;
  float G = (NdotV/(NdotV*(1.0-k)+k)) * (NdotL/(NdotL*(1.0-k)+k));
  vec3 F = F0 + (1.0-F0)*pow(clamp(1.0-HdotV,0.0,1.0),5.0);
  vec3 spec = (D*G*F)/max(4.0*NdotV*NdotL,0.001);
  vec3 kD = (1.0-F)*(1.0-metallic);

  float sh = (det == 3) ? 1.0 : sampleShadow();
  vec3 direct = (kD*albedo/3.14159 + spec)*vec3(2.45,1.56,0.98)*NdotL*(0.12+0.88*sh);
  vec3 ambient = mix(vec3(0.18,0.10,0.08), vec3(0.14,0.21,0.36), N.y*0.5+0.5)*albedo*ao*(1.0-metallic*0.38)*0.72;
  vec3 rim = vec3(1.0,0.52,0.26)*pow(1.0-NdotV,3.4)*ao*(0.12+0.26*(1.0-rough))*max(dot(-L,V)*0.5+0.5,0.18);
  vec3 dyn = vec3(0.0);
  if (uFlash > 0.01) {
    vec3 dv = uFlashPos - vWorldPos;
    dyn += albedo*vec3(2.0,1.0,0.38)*(uFlash*90.0/max(dot(dv,dv),1.0))*max(dot(N,normalize(dv)),0.2);
  }
  if (uExp > 0.01) {
    vec3 ev = uExpPos - vWorldPos;
    dyn += albedo*vec3(2.1,0.72,0.22)*(uExp*190.0/max(dot(ev,ev),1.5))*max(dot(N,normalize(ev)),0.15);
  }
  vec3 emitCol = (det == 3) ? vec3(1.5,0.32,0.06)*emit : albedo*emit;
  vec3 lit = direct + ambient + rim + dyn + emitCol;

  float dist = length(vWorldPos - uCamPos);
  float fogF = 1.0 - exp(-pow(dist*uFog, 1.45));
  vec3 fogCol = mix(vec3(0.58,0.28,0.19), vec3(0.96,0.44,0.19), pow(max(dot(-V,L),0.0),3.0));
  lit = mix(lit, fogCol, clamp(fogF, 0.0, det == 3 ? 0.36 : 0.90));
  fragColor = vec4(pow(aces(lit * 1.04), vec3(1.0/2.2)), 1.0);
}`;

const PART_VS = `#version 300 es
precision highp float;
layout(location=0) in vec2 aCorner;
uniform mat4 uViewProj;
uniform vec3 uPos, uRight, uUp;
uniform float uSize;
out vec2 vQ;
void main() {
  vQ = aCorner;
  vec3 wp = uPos + (uRight*aCorner.x + uUp*aCorner.y)*uSize;
  gl_Position = uViewProj * vec4(wp, 1.0);
}`;

const PART_FS = `#version 300 es
precision highp float;
in vec2 vQ;
uniform vec4 uColor;
out vec4 fragColor;
void main() {
  float r = length(vQ);
  if (r > 1.0) discard;
  float soft = pow(1.0 - r, 1.55);
  fragColor = vec4(uColor.rgb, uColor.a * soft);
}`;

function compile(gl, vsSrc, fsSrc) {
  const mk = (type, src) => {
    const s = gl.createShader(type);
    gl.shaderSource(s, src);
    gl.compileShader(s);
    if (!gl.getShaderParameter(s, gl.COMPILE_STATUS)) throw new Error(gl.getShaderInfoLog(s));
    return s;
  };
  const p = gl.createProgram();
  gl.attachShader(p, mk(gl.VERTEX_SHADER, vsSrc));
  gl.attachShader(p, mk(gl.FRAGMENT_SHADER, fsSrc));
  gl.linkProgram(p);
  if (!gl.getProgramParameter(p, gl.LINK_STATUS)) throw new Error(gl.getProgramInfoLog(p));
  return p;
}

export class WebGLWorld {
  constructor(canvas, world) {
    this.canvas = canvas;
    this.gl = canvas.getContext('webgl2', { antialias: true, depth: true, powerPreference: 'high-performance' });
    this.ready = false;
    this.assets = null;
    if (!this.gl) return;
    const gl = this.gl;

    this.skyProg = compile(gl, SKY_VS, SKY_FS);
    this.shadowProg = compile(gl, SHADOW_VS, SHADOW_FS);
    this.pbrProg = compile(gl, PBR_VS, PBR_FS);
    this.partProg = compile(gl, PART_VS, PART_FS);

    // Shadow framebuffer (2048x2048 depth)
    this.shadowTex = gl.createTexture();
    gl.bindTexture(gl.TEXTURE_2D, this.shadowTex);
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.DEPTH_COMPONENT24, 2048, 2048, 0, gl.DEPTH_COMPONENT, gl.UNSIGNED_INT, null);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_COMPARE_MODE, gl.COMPARE_REF_TO_TEXTURE);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_COMPARE_FUNC, gl.LEQUAL);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
    this.shadowFB = gl.createFramebuffer();
    gl.bindFramebuffer(gl.FRAMEBUFFER, this.shadowFB);
    gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.DEPTH_ATTACHMENT, gl.TEXTURE_2D, this.shadowTex, 0);
    gl.bindFramebuffer(gl.FRAMEBUFFER, null);

    // Simple procedural VAOs: ground, horizon, unit box (shell/debris), particle quad.
    this.skyVAO = gl.createVertexArray();
    this.groundVAO = this._makeSimpleMesh(this._buildGround());
    this.horizonVAO = this._makeSimpleMesh(this._buildHorizon(world.horizon));
    this.boxVAO = this._makeSimpleMesh(this._buildBox(0.28, 0.24, 0.95, [1, 0.85, 0.45], [0.25, 0.0, 3.8, 1.0]));

    this.quadVAO = gl.createVertexArray();
    gl.bindVertexArray(this.quadVAO);
    const qb = gl.createBuffer();
    gl.bindBuffer(gl.ARRAY_BUFFER, qb);
    gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1,-1, 1,-1, 1,1, -1,-1, 1,1, -1,1]), gl.STATIC_DRAW);
    gl.enableVertexAttribArray(0);
    gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 0, 0);
    gl.bindVertexArray(null);

    this.ready = true;
    this._loadAssets();
  }

  _makeSimpleMesh(data) {
    const gl = this.gl;
    const vao = gl.createVertexArray();
    gl.bindVertexArray(vao);
    const buf = gl.createBuffer();
    gl.bindBuffer(gl.ARRAY_BUFFER, buf);
    gl.bufferData(gl.ARRAY_BUFFER, data.verts, gl.STATIC_DRAW);
    const stride = 13 * 4;
    gl.enableVertexAttribArray(0); gl.vertexAttribPointer(0, 3, gl.FLOAT, false, stride, 0);
    gl.enableVertexAttribArray(1); gl.vertexAttribPointer(1, 3, gl.FLOAT, false, stride, 12);
    gl.enableVertexAttribArray(2); gl.vertexAttribPointer(2, 3, gl.FLOAT, false, stride, 24);
    gl.enableVertexAttribArray(3); gl.vertexAttribPointer(3, 4, gl.FLOAT, false, stride, 36);
    gl.bindVertexArray(null);
    return { vao, count: data.count };
  }

  _pushTri(out, a, b, c, col, mat) {
    const u = [b[0]-a[0], b[1]-a[1], b[2]-a[2]];
    const v = [c[0]-a[0], c[1]-a[1], c[2]-a[2]];
    const n = vec3Norm(...vec3Cross(u, v));
    for (const p of [a, b, c]) {
      out.push(p[0], p[1], p[2], n[0], n[1], n[2], col[0], col[1], col[2], mat[0], mat[1], mat[2], mat[3]);
    }
  }

  _buildGround() {
    const out = [];
    const r = 380;
    const col = [0.56, 0.39, 0.25], mat = [0.90, 0.0, 0.0, 1.0];
    this._pushTri(out, [-r,0,-r], [-r,0,r], [r,0,r], col, mat);
    this._pushTri(out, [-r,0,-r], [r,0,r], [r,0,-r], col, mat);
    return { verts: new Float32Array(out), count: out.length / 13 };
  }

  _buildHorizon(ring) {
    const out = [];
    const rIn = 290, rOut = 365, hScale = 96;
    const col = [0.24, 0.16, 0.14], mat = [0.95, 0.0, 0.0, 1.0];
    for (let i = 0; i < ring.length; i++) {
      const a = ring[i], b = ring[(i+1) % ring.length];
      const ca = Math.cos(a.angle), sa = Math.sin(a.angle);
      const cb = Math.cos(b.angle), sb = Math.sin(b.angle);
      const i0=[sa*rIn,-2,ca*rIn], i1=[sb*rIn,-2,cb*rIn];
      const p0=[sa*(rIn+28),a.height*hScale,ca*(rIn+28)], p1=[sb*(rIn+28),b.height*hScale,cb*(rIn+28)];
      const o0=[sa*rOut,-2,ca*rOut], o1=[sb*rOut,-2,cb*rOut];
      this._pushTri(out, i0, p0, p1, col, mat); this._pushTri(out, i0, p1, i1, col, mat);
      this._pushTri(out, p0, o0, o1, col, mat); this._pushTri(out, p0, o1, p1, col, mat);
    }
    return { verts: new Float32Array(out), count: out.length / 13 };
  }

  _buildBox(hx, hy, hz, col, mat) {
    const out = [];
    const p = (sx,sy,sz) => [sx*hx, sy*hy, sz*hz];
    const q = (a,b,c,d) => { this._pushTri(out,a,b,c,col,mat); this._pushTri(out,a,c,d,col,mat); };
    q(p(-1,-1,1),p(1,-1,1),p(1,1,1),p(-1,1,1));
    q(p(1,-1,-1),p(-1,-1,-1),p(-1,1,-1),p(1,1,-1));
    q(p(1,-1,1),p(1,-1,-1),p(1,1,-1),p(1,1,1));
    q(p(-1,-1,-1),p(-1,-1,1),p(-1,1,1),p(-1,1,-1));
    q(p(-1,1,1),p(1,1,1),p(1,1,-1),p(-1,1,-1));
    q(p(-1,-1,-1),p(1,-1,-1),p(1,-1,1),p(-1,-1,1));
    return { verts: new Float32Array(out), count: out.length / 13 };
  }

  async _loadAssets() {
    try {
      const resp = await fetch('TankAssets.mesh');
      if (!resp.ok) return;
      const buf = await resp.arrayBuffer();
      const dv = new DataView(buf);
      const magic = String.fromCharCode(dv.getUint8(0), dv.getUint8(1), dv.getUint8(2), dv.getUint8(3));
      if (magic !== 'TNK1') return;

      let at = 4;
      const u32 = () => { const v = dv.getUint32(at, true); at += 4; return v; };
      const f32 = () => { const v = dv.getFloat32(at, true); at += 4; return v; };

      const matCount = u32();
      const mats = [];
      for (let i = 0; i < matCount; i++) {
        mats.push([f32(), f32(), f32(), f32(), f32(), f32()]); // r,g,b,rough,metal,emit
      }
      const meshCount = u32();
      const ranges = [];
      let tv = 0, ti = 0;
      for (let i = 0; i < meshCount; i++) {
        const vc = u32(), ic = u32();
        ranges.push({ baseV: tv, firstI: ti, countI: ic });
        tv += vc; ti += ic;
      }

      // Unpack TNK1 (32 bytes/vert) into interleaved GL vertex buffer (13 floats/vert)
      const verts = new Float32Array(tv * 13);
      for (let i = 0; i < tv; i++) {
        const px = f32(), py = f32(), pz = f32();
        const nx = f32(), ny = f32(), nz = f32();
        const mi = u32();
        const ao = f32();
        const m = mats[mi] || [0.5,0.5,0.5,0.5,0.5,0];
        const o = i * 13;
        verts[o]=px; verts[o+1]=py; verts[o+2]=pz;
        verts[o+3]=nx; verts[o+4]=ny; verts[o+5]=nz;
        verts[o+6]=m[0]; verts[o+7]=m[1]; verts[o+8]=m[2];
        verts[o+9]=m[3]; verts[o+10]=m[4]; verts[o+11]=m[5]; verts[o+12]=ao;
      }
      const rawIndices = new Uint32Array(buf, at, ti);
      const indices = new Uint32Array(ti);
      for (const r of ranges) {
        for (let k = 0; k < r.countI; k++) {
          indices[r.firstI + k] = rawIndices[r.firstI + k] + r.baseV;
        }
      }

      const gl = this.gl;
      const vao = gl.createVertexArray();
      gl.bindVertexArray(vao);
      const vb = gl.createBuffer();
      gl.bindBuffer(gl.ARRAY_BUFFER, vb);
      gl.bufferData(gl.ARRAY_BUFFER, verts, gl.STATIC_DRAW);
      const ib = gl.createBuffer();
      gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, ib);
      gl.bufferData(gl.ELEMENT_ARRAY_BUFFER, indices, gl.STATIC_DRAW);
      const stride = 13 * 4;
      gl.enableVertexAttribArray(0); gl.vertexAttribPointer(0, 3, gl.FLOAT, false, stride, 0);
      gl.enableVertexAttribArray(1); gl.vertexAttribPointer(1, 3, gl.FLOAT, false, stride, 12);
      gl.enableVertexAttribArray(2); gl.vertexAttribPointer(2, 3, gl.FLOAT, false, stride, 24);
      gl.enableVertexAttribArray(3); gl.vertexAttribPointer(3, 4, gl.FLOAT, false, stride, 36);
      gl.bindVertexArray(null);

      // Order matches AssetMeshKind in Swift: hull, turret, barrel, supertankHull, supertankTurret, missile, saucer, pyramid, bunker, monolith
      this.assets = { vao, ranges };
    } catch (e) {
      console.warn('Could not load TankAssets.mesh', e);
    }
  }

  render(sim) {
    if (!this.ready) return;
    const gl = this.gl;
    const w = this.canvas.width, h = this.canvas.height;
    const aspect = w / Math.max(1, h);
    const p = sim.player;

    const shakeX = p.screenShake > 0 ? Math.sin(sim.time * 67) * p.screenShake * 0.22 : 0;
    const shakeY = p.screenShake > 0 ? Math.cos(sim.time * 59) * p.screenShake * 0.16 : 0;
    const eye = [p.x + p.rightX * shakeX, 2.68 + shakeY, p.z + p.rightZ * shakeX];
    const fwd = vec3Norm(p.fwdX, p.pitchRock * 0.6, p.fwdZ);
    const right = vec3Norm(...vec3Cross([0,1,0], fwd));
    const up = vec3Cross(fwd, right);

    const view = mat4LookAt(eye, [eye[0]+fwd[0]*20, eye[1]+fwd[1]*20, eye[2]+fwd[2]*20], [0,1,0]);
    const proj = mat4Perspective(0.96, aspect, 0.4, 620);
    const viewProj = mat4Mul(proj, view);
    const sunDir = vec3Norm(-0.62, 0.34, 0.71);

    const fcx = eye[0] + fwd[0] * 38, fcz = eye[2] + fwd[2] * 38;
    const lightView = mat4LookAt([fcx+sunDir[0]*140, sunDir[1]*140, fcz+sunDir[2]*140], [fcx, 0, fcz], [0,1,0]);
    const lightProj = mat4Ortho(-95, 95, -95, 95, 10, 290);
    const lightVP = mat4Mul(lightProj, lightView);

    const drawList = [];
    if (this.assets) {
      for (const obs of sim.world.obstacles) {
        const idx = obs.kind === 'pyramid' ? 7 : obs.kind === 'cube' ? 8 : 9;
        drawList.push({ idx, model: mat4TRS(obs.x, 0, obs.z, obs.yaw, obs.radius, obs.height, obs.radius), tint: [1,1,1], emit: 0, detail: 1 });
      }
      for (const e of sim.enemies) {
        if (!e.alive) continue;
        if (e.kind === 'missile') {
          drawList.push({ idx: 5, model: mat4TRS(e.x, e.y, e.z, e.heading, 1,1,1), tint: [1,1,1], emit: (sim.time*12)%1<0.5?2.0:0.4, detail: 0 });
        } else if (e.kind === 'saucer') {
          drawList.push({ idx: 6, model: mat4TRS(e.x, e.y, e.z, e.treadPhase, 1,1,1), tint: [1,1,1], emit: 1.4, detail: 0 });
        } else {
          const m = mat4TRS(e.x, 0, e.z, e.heading, 1,1,1);
          const tel = (e.telegraphTimer > 0 && (sim.time*16)%1 < 0.55) ? 2.8 : 0;
          const tint = tel > 0 ? [1.2, 0.92, 0.85] : [1,1,1];
          const sup = e.kind === 'supertank';
          drawList.push({ idx: sup ? 3 : 0, model: m, tint, emit: tel*0.4, detail: 0 });
          drawList.push({ idx: sup ? 4 : 1, model: m, tint, emit: tel, detail: 0 });
          const bm = mat4Mul(m, mat4TRS(0, 1.72, 1.0 - e.recoil*0.72, 0, 1,1,1));
          drawList.push({ idx: 2, model: bm, tint: tel > 0 ? [2.1,0.95,0.45] : [1,1,1], emit: tel, detail: 0 });
        }
      }
      if (sim.mode === 'playing' || sim.mode === 'paused') {
        const pm = mat4TRS(p.x, 0, p.z, p.heading, 1,1,1);
        const bm = mat4Mul(mat4Mul(pm, mat4TRS(0, 1.38, 1.25 - p.recoil*0.68, 0, 0.84, 0.84, 0.95)), mat4RotX(p.pitchRock));
        drawList.push({ idx: 2, model: bm, tint: [1,1,1], emit: 0, detail: 0 });
      }
    }

    // 1. Shadow pass
    gl.bindFramebuffer(gl.FRAMEBUFFER, this.shadowFB);
    gl.viewport(0, 0, 2048, 2048);
    gl.clear(gl.DEPTH_BUFFER_BIT);
    gl.enable(gl.DEPTH_TEST);
    gl.depthMask(true);
    gl.disable(gl.BLEND);
    gl.useProgram(this.shadowProg);
    gl.uniformMatrix4fv(gl.getUniformLocation(this.shadowProg, 'uLightVP'), false, lightVP);
    const shModelLoc = gl.getUniformLocation(this.shadowProg, 'uModel');
    if (this.assets) {
      gl.bindVertexArray(this.assets.vao);
      for (const it of drawList) {
        const r = this.assets.ranges[it.idx];
        gl.uniformMatrix4fv(shModelLoc, false, it.model);
        gl.drawElements(gl.TRIANGLES, r.countI, gl.UNSIGNED_INT, r.firstI * 4);
      }
    }

    // 2. Main color pass
    gl.bindFramebuffer(gl.FRAMEBUFFER, null);
    gl.viewport(0, 0, w, h);
    gl.clearColor(0.05, 0.04, 0.06, 1);
    gl.clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT);

    // Sky dome
    gl.depthMask(false);
    gl.depthFunc(gl.ALWAYS);
    gl.useProgram(this.skyProg);
    gl.uniform3fv(gl.getUniformLocation(this.skyProg, 'uCamFwd'), fwd);
    gl.uniform3fv(gl.getUniformLocation(this.skyProg, 'uCamRight'), right);
    gl.uniform3fv(gl.getUniformLocation(this.skyProg, 'uCamUp'), up);
    gl.uniform3fv(gl.getUniformLocation(this.skyProg, 'uSunDir'), sunDir);
    gl.uniform1f(gl.getUniformLocation(this.skyProg, 'uAspect'), aspect);
    gl.uniform1f(gl.getUniformLocation(this.skyProg, 'uTime'), sim.time);
    gl.bindVertexArray(this.skyVAO);
    gl.drawArrays(gl.TRIANGLES, 0, 3);

    // PBR geometry
    gl.depthFunc(gl.LEQUAL);
    gl.depthMask(true);
    gl.useProgram(this.pbrProg);
    const u = n => gl.getUniformLocation(this.pbrProg, n);
    gl.uniformMatrix4fv(u('uViewProj'), false, viewProj);
    gl.uniformMatrix4fv(u('uLightVP'), false, lightVP);
    gl.uniform3fv(u('uCamPos'), eye);
    gl.uniform3fv(u('uSunDir'), sunDir);
    gl.uniform3f(u('uFlashPos'), p.x + p.fwdX*4.5, 2.0, p.z + p.fwdZ*4.5);
    gl.uniform1f(u('uFlash'), p.muzzleFlash);
    const lastEx = sim.explosions[sim.explosions.length - 1];
    gl.uniform3f(u('uExpPos'), lastEx ? lastEx.x : 0, lastEx ? lastEx.y + 1.5 : 0, lastEx ? lastEx.z : 0);
    gl.uniform1f(u('uExp'), lastEx ? Math.max(0, 1 - lastEx.age / lastEx.duration) * lastEx.scale : 0);
    gl.uniform1f(u('uFog'), 0.0028);
    gl.activeTexture(gl.TEXTURE0);
    gl.bindTexture(gl.TEXTURE_2D, this.shadowTex);
    gl.uniform1i(u('uShadowMap'), 0);

    const drawSimple = (mesh, model, detail, tint, emit=0) => {
      gl.uniformMatrix4fv(u('uModel'), false, model);
      gl.uniform1f(u('uDetail'), detail);
      gl.uniform3fv(u('uTint'), tint);
      gl.uniform1f(u('uEmitBoost'), emit);
      gl.bindVertexArray(mesh.vao);
      gl.drawArrays(gl.TRIANGLES, 0, mesh.count);
    };
    const id = mat4Identity();
    drawSimple(this.groundVAO, id, 2, [1,1,1]);
    drawSimple(this.horizonVAO, id, 3, [1,1,1]);
    for (const s of sim.shells) {
      drawSimple(this.boxVAO, mat4TRS(s.x, s.y, s.z, Math.atan2(s.vx, s.vz), 1, 1, 1.35), 4, s.fromPlayer ? [1,0.9,0.55] : [1,0.3,0.14], 2.5);
    }
    for (const d of sim.debris) {
      const m = mat4Mul(mat4TRS(d.x, d.y, d.z, d.rotY, d.size*1.4, d.size*0.5, d.size), mat4RotX(d.rotX));
      drawSimple(this.boxVAO, m, 0, d.isHot ? [1.2,0.45,0.12] : [0.22,0.23,0.20], d.isHot ? 1.8 : 0);
    }

    if (this.assets) {
      gl.bindVertexArray(this.assets.vao);
      for (const it of drawList) {
        const r = this.assets.ranges[it.idx];
        gl.uniformMatrix4fv(u('uModel'), false, it.model);
        gl.uniform1f(u('uDetail'), it.detail);
        gl.uniform3fv(u('uTint'), it.tint);
        gl.uniform1f(u('uEmitBoost'), it.emit);
        gl.drawElements(gl.TRIANGLES, r.countI, gl.UNSIGNED_INT, r.firstI * 4);
      }
    }

    // Soft billboard particles
    gl.enable(gl.BLEND);
    gl.blendFunc(gl.SRC_ALPHA, gl.ONE_MINUS_SRC_ALPHA);
    gl.depthMask(false);
    gl.useProgram(this.partProg);
    const pu = n => gl.getUniformLocation(this.partProg, n);
    gl.uniformMatrix4fv(pu('uViewProj'), false, viewProj);
    gl.uniform3fv(pu('uRight'), right);
    gl.uniform3fv(pu('uUp'), up);
    gl.bindVertexArray(this.quadVAO);
    if (p.muzzleFlash > 0.08) {
      gl.uniform3f(pu('uPos'), p.x+p.fwdX*5.0, 1.82, p.z+p.fwdZ*5.0);
      gl.uniform1f(pu('uSize'), 1.3 + p.muzzleFlash*2.1);
      gl.uniform4f(pu('uColor'), 1.0, 0.78, 0.32, p.muzzleFlash*0.9);
      gl.drawArrays(gl.TRIANGLES, 0, 6);
    }
    for (const pf of sim.puffs) {
      const t = pf.age / Math.max(pf.duration, 0.01);
      const fade = Math.max(0, 1 - t);
      gl.uniform3f(pu('uPos'), pf.x, pf.y, pf.z);
      gl.uniform1f(pu('uSize'), pf.size);
      if (pf.isFire) gl.uniform4f(pu('uColor'), 1.0, Math.max(0.2, 0.85 - t*0.7), Math.max(0.05, 0.32 - t*0.3), fade*0.88);
      else { const sh = 0.50 - t*0.16; gl.uniform4f(pu('uColor'), sh, sh*0.78, sh*0.62, fade*0.42); }
      gl.drawArrays(gl.TRIANGLES, 0, 6);
    }
    gl.disable(gl.BLEND);
    gl.depthMask(true);
  }
}
