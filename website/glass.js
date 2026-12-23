// The m of the logo in real glass, in front of a wall of records. Three tubes, lit and bent by WebGL
// without any library. shape.js comes from branding/brand.py.
"use strict";
window.musycaGlass = (canvas, covers) => {
  const M = window.MUSYCA;
  const gl = canvas.getContext("webgl2", { antialias: true, alpha: true, premultipliedAlpha: true, powerPreference: "high-performance" });
  if (!gl) return null;
  const at = (x, y) => [(x - 512) / 100, (512 - y) / 100];
  const R = 0.205, STEPS = 28;

  // ---- The three lines, as rings around a path

  function path(shift) {
    const turn = M.turn, x = 512 - 3 * turn, wide = turn + shift, tight = turn - shift, up = M.crown + turn, low = M.foot - turn, pts = [];
    const straight = (x0, y0, y1) => { const n = Math.ceil(Math.abs(y1 - y0) / 4); for (let i = 0; i < n; i++) pts.push([x0, y0 + (y1 - y0) * i / n]); };
    const bend = (cx, cy, r, way) => { const n = Math.ceil(Math.PI * r / 3); for (let i = 0; i < n; i++) { const a = Math.PI * (1 - i / n); pts.push([cx + r * Math.cos(a), cy - way * r * Math.sin(a)]); } };
    straight(x - shift, M.foot, up); bend(x + turn, up, wide, 1);
    straight(x + 2 * turn + shift, up, low); bend(x + 3 * turn, low, tight, -1);
    straight(x + 4 * turn - shift, low, up); bend(x + 5 * turn, up, wide, 1);
    straight(x + 6 * turn + shift, up, M.foot); pts.push([x + 6 * turn + shift, M.foot]);
    return pts.map(([a, b]) => at(a, b));
  }
  const data = [], index = [];
  [M.pitch, 0, -M.pitch].forEach((shift, line) => {
    const raw = path(shift), walk = [0];
    for (let i = 1; i < raw.length; i++) walk.push(walk[i - 1] + Math.hypot(raw[i][0] - raw[i - 1][0], raw[i][1] - raw[i - 1][1]));
    const whole = walk[walk.length - 1], stops = [];
    // Close rings at both ends keep them round
    for (let s = 0; s < whole;) { stops.push(s); const near = Math.min(s, whole - s); s += near < R * 1.2 ? 0.016 : 0.045; }
    stops.push(whole);
    let k = 0;
    const first = data.length / 8;
    stops.forEach((s, ring) => {
      while (k < walk.length - 2 && walk[k + 1] < s) k++;
      const t = (s - walk[k]) / Math.max(1e-6, walk[k + 1] - walk[k]), a = raw[k], b = raw[k + 1];
      const before = raw[Math.max(0, k - 1)], after = raw[Math.min(raw.length - 1, k + 2)];
      const x = a[0] + (b[0] - a[0]) * t, y = a[1] + (b[1] - a[1]) * t, dx = after[0] - before[0], dy = after[1] - before[1], l = Math.hypot(dx, dy);
      for (let i = 0; i <= STEPS; i++) {
        const angle = i / STEPS * Math.PI * 2;
        data.push(x, y, dx / l, dy / l, Math.cos(angle), Math.sin(angle), s, line + whole / 100);
      }
      if (ring) for (let i = 0; i < STEPS; i++) {
        const p = first + (ring - 1) * (STEPS + 1) + i, q = p + STEPS + 1;
        index.push(p, q, p + 1, p + 1, q, q + 1);
      }
    });
  });

  // ---- Shaders

  const SHARED = `#version 300 es
precision highp float;
uniform vec3 uEye; uniform mat4 uView; uniform vec2 uLamp; uniform float uTime, uLit, uDoor, uGrow, uPart; uniform vec4 uBeat;
const float R = ${R.toFixed(3)}, WALL = -3.1;
const vec3 A = vec3(1.0,.36,.05), B = vec3(1.0,.045,.15), C = vec3(.62,.015,.36);
vec3 ink(vec2 p){ float k = clamp((p.x + 3.4 - p.y * .55) / 7.2, 0., 1.); return k < .5 ? mix(A, B, k * 2.) : mix(B, C, k * 2. - 1.); }`;
  const WALLS = `
uniform highp sampler2DArray uCovers;
// How far a point is from the middle line of the m
float bend(vec2 p, vec2 c, float r, float way){ p -= c; return p.y * way > 0. ? abs(length(p) - r) : min(length(p - vec2(r, 0.)), length(p + vec2(r, 0.))); }
float post(vec2 p, float x, float a, float b){ p.x -= x; p.y -= clamp(p.y, a, b); return length(p); }
float middle(vec2 p){
  const float t = .96, up = .86, low = -.86, foot = -1.82;
  float d = min(post(p, -3. * t, foot, up), post(p, 3. * t, foot, up));
  d = min(d, min(post(p, -t, low, up), post(p, t, low, up)));
  return min(d, min(min(bend(p, vec2(-2. * t, up), t, 1.), bend(p, vec2(2. * t, up), t, 1.)), bend(p, vec2(0., low), t, -1.)));
}
vec3 wall(vec2 p, float soft){
  const float tile = 1.62;
  float a = -.13; vec2 q = mat2(cos(a), sin(a), -sin(a), cos(a)) * p / tile;
  vec2 dx = dFdx(q), dy = dFdy(q); float px = max(length(vec2(dx.x, dy.x)), length(vec2(dx.y, dy.y)));
  float row = floor(q.y), way = mod(row, 2.) * 2. - 1.;
  // The rows part for whoever comes through
  q.x += way * (uTime * .022 + uPart * uPart * 6.) + row * .37;
  vec2 cell = floor(q), f = fract(q) - .5;
  vec2 e = abs(f) - (.462 - .05); float edge = length(max(e, 0.)) - .05, w = max(px * .7, .0015) + soft * .012;
  float on = 1. - smoothstep(-w, w, edge);
  float id = mod(cell.x * 3. + cell.y * 5. + 64., 8.);
  // Too steep to have a size: use the small picture
  float steep = smoothstep(.12, .5, px); dx *= 1. - .6 * steep; dy *= 1. - .6 * steep; on = mix(on, .8, steep);
  float more = 1. + soft * 5.; dx *= more; dy *= more;
  vec2 at = vec2(f.x, -f.y) / .924 + .5, u = vec2(dx.x, -dx.y) / .924, v = vec2(dy.x, -dy.y) / .924;
  vec3 c;
  // Out of focus: four looks instead of one, or the small picture shows its squares
  if (soft > .5) {
    c = (textureGrad(uCovers, vec3(at + .14 * u + .42 * v, id), u * .5, v * .5).rgb + textureGrad(uCovers, vec3(at - .42 * u + .14 * v, id), u * .5, v * .5).rgb
      + textureGrad(uCovers, vec3(at + .42 * u - .14 * v, id), u * .5, v * .5).rgb + textureGrad(uCovers, vec3(at - .14 * u - .42 * v, id), u * .5, v * .5).rgb) * .25;
  } else c = textureGrad(uCovers, vec3(at, id), u, v).rgb;
  c *= c;
  vec2 to = p - uLamp; float lit = exp(-dot(to, to) / mix(22., 7.5, soft)) * uLit;
  return mix(vec3(.010, .002, .008), c, on) * (.022 + 1.3 * lit * (1. + .5 * uBeat.w)) + vec3(.012, .002, .010);
}`;
  const FULL_V = `#version 300 es
in vec2 p; out vec2 v; void main(){ v = p; gl_Position = vec4(p, .9999, 1.); }`;
  const FULL_F = SHARED + WALLS + `
uniform mat4 uBack; in vec2 v; out vec4 o;
void main(){
  vec4 h = uBack * vec4(v, 1., 1.); vec3 d = normalize(h.xyz / h.w - uEye);
  vec2 p = uEye.xy + d.xy * (WALL - uEye.z) / d.z;
  // Behind the logo the records stay quiet, and quieter still for whoever comes through
  vec3 c = wall(p, 1.); c = mix(c, dot(c, vec3(.3, .5, .2)) * vec3(1., .5, .78), .45) * .46 * (1. - .8 * uPart);
  // Light that came through the glass: a dark band with a bright line down its middle
  vec2 s = p * .93 + (uLamp - p) * .10; float m = middle(s), l = min(m, abs(m - .5)), on = uGrow * uLit;
  c *= 1. - .62 * on * smoothstep(R * 2.1, R * .3, l);
  c += ink(s) * on * .75 * exp(-pow(l / (R * .34), 2.)) * exp(-dot(p - uLamp, p - uLamp) / 16.);
  // The last arch is a door
  vec2 g = uEye.xy + d.xy * (0. - uEye.z) / d.z - vec2(1.92, 0.); g.y -= clamp(g.y, -9., .86);
  float open = uEye.z > 0. ? (1. - smoothstep(-.01, .01, length(g) - .46)) * uDoor : 1.;
  c = c / (1. + .22 * c); c = pow(c, vec3(1. / 2.2));
  c += (fract(sin(dot(gl_FragCoord.xy, vec2(12.9898, 78.233))) * 43758.5453) - .5) / 255.;
  o = vec4(c, 1.) * (1. - open);
}`;
  const TUBE_V = SHARED + `
layout(location=0) in vec4 path; layout(location=1) in vec4 ring;
centroid out vec3 vAt, vN, vAxis;
void main(){
  float line = floor(ring.w), whole = fract(ring.w) * 100., s = ring.z;
  vec3 axis = vec3(path.zw, 0.), side = vec3(-path.w, path.z, 0.);
  // It is drawn like a line is, from its first foot to its last
  float tip = whole * clamp(uGrow * 1.12 - line * .05, 0., 1.), end = min(s, tip - s);
  float k = clamp(1. - end / R, 0., 1.), r = end <= 0. ? 0. : sqrt(1. - k * k);
  float toward = s < tip * .5 ? -1. : 1.;
  // The music runs along it
  float beat = line < .5 ? uBeat.x : line < 1.5 ? uBeat.y : uBeat.z;
  vec3 c = vec3(path.xy, 0.);
  c += side * beat * .09 * sin(s * 2.6 - uTime * 7. + line) * smoothstep(0., 1.2, end);
  c.z += .10 * sin(s * .55 + uTime * .8 + line * .5);
  vec3 n = side * ring.x + vec3(0., 0., 1.) * ring.y;
  vAt = c + n * R * r * (1. + beat * .10); vN = n * r + axis * k * toward; vAxis = axis;
  gl_Position = uView * vec4(vAt, 1.);
}`;
  const TUBE_F = SHARED + WALLS + `
centroid in vec3 vAt, vN, vAxis; out vec4 o;
float box(vec2 p, vec2 c, vec2 h, float soft){ vec2 d = abs(p - c) - h; return (1. - smoothstep(-soft, soft, d.x)) * (1. - smoothstep(-soft, soft, d.y)); }
// A studio: a tall window, a strip light, and the glow of the floor
vec3 studio(vec3 r){
  vec2 q = r.xy / (max(r.z, 0.) + .35);
  vec3 c = vec3(1., .97, .95) * 5.5 * box(q, vec2(-.80, .15), vec2(.17, 1.5), .05);
  c += vec3(1., .86, .88) * 1.6 * box(q, vec2(-.47, .15), vec2(.05, 1.5), .03);
  c += vec3(1., .97, .95) * 4.6 * box(q, vec2(.0, .98), vec2(.75, .17), .05);
  c += vec3(1., .45, .60) * 2.2 * box(q, vec2(1.25, -.1), vec2(.10, 1.2), .08);
  // Nothing of it is behind the glass
  c *= smoothstep(-.12, .22, r.z);
  return c + mix(vec3(.20, .015, .075), vec3(.03, .01, .05), smoothstep(-.6, .7, r.y));
}
vec3 through(vec3 v, vec3 n, vec3 a, float ior, out float inside){
  vec3 t = refract(v, n, 1. / ior), f = t - a * dot(t, a);
  float s = -2. * R * dot(f, n) / max(dot(f, f), .02); inside = clamp(s / (2. * R), 0., 1.6);
  vec3 e = n * R + t * s; e -= a * dot(e, a);
  vec3 u = refract(t, -normalize(e), ior); if (dot(u, u) < .1) u = reflect(t, -normalize(e));
  vec3 at = vAt + t * s;
  float k = (WALL - at.z) / min(u.z, -.16);
  return vec3(at.xy + u.xy * k, u.z);
}
void main(){
  vec3 v = normalize(vAt - uEye), n = normalize(vN), a = normalize(vAxis);
  if (dot(n, v) > 0.) n = normalize(n - v * dot(n, v) * 1.01);
  float facing = clamp(-dot(n, v), 0., 1.), deep;
  vec3 r = through(v, n, a, 1.42, deep), g = through(v, n, a, 1.46, deep), b = through(v, n, a, 1.51, deep);
  vec3 c = vec3(wall(r.xy, 0.).r, wall(g.xy, 0.).g, wall(b.xy, 0.).b);
  c = mix(c, vec3(dot(c, vec3(.33))), smoothstep(.30, .05, facing)) * (1. - .72 * uPart);
  vec3 tone = ink(vAt.xy);
  // Coloured glass: deeper where there is more of it, and its colour gathers at the edges
  float grey = dot(c, vec3(.3, .55, .15));
  c = mix(c * (tone * 1.75 + .12), grey * (tone * 2.8 + .03), .60) * mix(2., 2.7, smoothstep(.16, .34, tone.g));
  float rim = pow(1. - facing, 1.7);
  float lamp = exp(-dot(vAt.xy - uLamp, vAt.xy - uLamp) / 20.);
  float warm = smoothstep(.10, .55, tone.g * 1.6);
  c += tone * (.13 + .10 * warm + 1.15 * rim) * (.66 + .62 * lamp) * uLit;
  float shine = .045 + .955 * pow(1. - max(facing, .16), 5.);
  vec3 back = reflect(v, n);
  c = mix(c, studio(back) * (.25 + .75 * uLit), clamp(shine + .10, 0., 1.));
  // The far wall of the tube shows the window again, small and upside down
  vec3 far = reflect(refract(v, n, 1. / 1.46), normalize(vec3(n.xy * .6, -1.)));
  c += tone * studio(vec3(-far.xy, far.z)) * .05;
  c = c / (1. + .22 * c);
  o = vec4(pow(c, vec3(1. / 2.2)), 1.);
}`;
  const program = (v, f) => {
    const p = gl.createProgram();
    for (const [kind, text] of [[gl.VERTEX_SHADER, v], [gl.FRAGMENT_SHADER, f]]) {
      const s = gl.createShader(kind); gl.shaderSource(s, text); gl.compileShader(s); gl.attachShader(p, s);
    }
    gl.linkProgram(p);
    return p;
  };
  const full = program(FULL_V, FULL_F), tube = program(TUBE_V, TUBE_F);
  for (const p of [full, tube]) if (!gl.getProgramParameter(p, gl.LINK_STATUS)) {
    console.error(gl.getProgramInfoLog(p) || gl.getAttachedShaders(p).map((s) => gl.getShaderInfoLog(s)).join("\n"));
    return null;
  }
  const places = new Map([full, tube].map((p) => [p, new Proxy({}, { get: (t, name) => t[name] ??= gl.getUniformLocation(p, name) })]));

  const screen = gl.createVertexArray();
  gl.bindVertexArray(screen);
  gl.bindBuffer(gl.ARRAY_BUFFER, gl.createBuffer());
  gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1, -1, 3, -1, -1, 3]), gl.STATIC_DRAW);
  const corner = gl.getAttribLocation(full, "p");
  gl.enableVertexAttribArray(corner); gl.vertexAttribPointer(corner, 2, gl.FLOAT, false, 0, 0);
  const tubes = gl.createVertexArray();
  gl.bindVertexArray(tubes);
  gl.bindBuffer(gl.ARRAY_BUFFER, gl.createBuffer());
  gl.bufferData(gl.ARRAY_BUFFER, new Float32Array(data), gl.STATIC_DRAW);
  gl.enableVertexAttribArray(0); gl.vertexAttribPointer(0, 4, gl.FLOAT, false, 32, 0);
  gl.enableVertexAttribArray(1); gl.vertexAttribPointer(1, 4, gl.FLOAT, false, 32, 16);
  gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, gl.createBuffer());
  gl.bufferData(gl.ELEMENT_ARRAY_BUFFER, new Uint32Array(index), gl.STATIC_DRAW);
  gl.bindVertexArray(null);

  // ---- The records

  const SIZE = 512, texture = gl.createTexture();
  gl.bindTexture(gl.TEXTURE_2D_ARRAY, texture);
  gl.texStorage3D(gl.TEXTURE_2D_ARRAY, 10, gl.RGBA8, SIZE, SIZE, 8);
  gl.texParameteri(gl.TEXTURE_2D_ARRAY, gl.TEXTURE_MIN_FILTER, gl.LINEAR_MIPMAP_LINEAR);
  gl.texParameteri(gl.TEXTURE_2D_ARRAY, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
  gl.texParameteri(gl.TEXTURE_2D_ARRAY, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
  const sharper = gl.getExtension("EXT_texture_filter_anisotropic");
  if (sharper) gl.texParameterf(gl.TEXTURE_2D_ARRAY, sharper.TEXTURE_MAX_ANISOTROPY_EXT, 4);
  const ready = Promise.all(covers.map(async (address, i) => {
    const image = new Image(); image.src = address; await image.decode();
    const pad = document.createElement("canvas"); pad.width = pad.height = SIZE;
    pad.getContext("2d").drawImage(image, 0, 0, SIZE, SIZE);
    gl.bindTexture(gl.TEXTURE_2D_ARRAY, texture);
    gl.texSubImage3D(gl.TEXTURE_2D_ARRAY, 0, 0, 0, i, SIZE, SIZE, 1, gl.RGBA, gl.UNSIGNED_BYTE, pad);
  })).then(() => { gl.bindTexture(gl.TEXTURE_2D_ARRAY, texture); gl.generateMipmap(gl.TEXTURE_2D_ARRAY); });

  // ---- Drawing

  function perspective(tan, aspect, near, far) {
    return [1 / (tan * aspect), 0, 0, 0, 0, 1 / tan, 0, 0, 0, 0, (far + near) / (near - far), -1, 0, 0, 2 * far * near / (near - far), 0];
  }
  const TAN = Math.tan(17 * Math.PI / 180);
  const times = (a, b) => { const o = new Array(16).fill(0); for (let c = 0; c < 4; c++) for (let r = 0; r < 4; r++) for (let k = 0; k < 4; k++) o[c * 4 + r] += a[k * 4 + r] * b[c * 4 + k]; return o; };
  /** Looks from the eye to a point, and how to get back from the screen to the world */
  function look(eye, to, aspect) {
    const norm = (v) => { const l = Math.hypot(...v); return v.map((x) => x / l); };
    const cross = (a, b) => [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]];
    const z = norm([eye[0] - to[0], eye[1] - to[1], eye[2] - to[2]]), x = norm(cross([0, 1, 0], z)), y = cross(z, x);
    const dot = (a) => -(a[0] * eye[0] + a[1] * eye[1] + a[2] * eye[2]);
    const view = [x[0], y[0], z[0], 0, x[1], y[1], z[1], 0, x[2], y[2], z[2], 0, dot(x), dot(y), dot(z), 1];
    // Straight from a corner of the screen to a point one step ahead
    const back = [x[0] * TAN * aspect, x[1] * TAN * aspect, x[2] * TAN * aspect, 0, y[0] * TAN, y[1] * TAN, y[2] * TAN, 0, 0, 0, 0, 0, eye[0] - z[0], eye[1] - z[1], eye[2] - z[2], 1];
    return [times(perspective(TAN, aspect, 0.02, 60), view), back];
  }

  return {
    ready, tan: TAN,
    /** eye, to: where from and where to. The rest is between 0 and 1 */
    draw({ eye, to, time, lamp, lit = 1, grow = 1, door = 0, part = 0, beat = [0, 0, 0, 0] }) {
      const width = canvas.width, height = canvas.height;
      gl.viewport(0, 0, width, height);
      gl.clearColor(0, 0, 0, 0); gl.clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT);
      const [view, back] = look(eye, to, width / height);
      for (const [p, shape] of [[tube, tubes], [full, screen]]) {
        const u = places.get(p);
        gl.useProgram(p); gl.bindVertexArray(shape);
        gl.uniform3fv(u.uEye, eye); gl.uniformMatrix4fv(u.uView, false, view); gl.uniformMatrix4fv(u.uBack, false, back);
        gl.uniform2fv(u.uLamp, lamp); gl.uniform1f(u.uTime, time); gl.uniform1f(u.uLit, lit); gl.uniform1f(u.uDoor, door);
        gl.uniform1f(u.uGrow, grow); gl.uniform1f(u.uPart, part); gl.uniform4fv(u.uBeat, beat); gl.uniform1i(u.uCovers, 0);
        gl.enable(gl.DEPTH_TEST); gl.depthFunc(gl.LEQUAL);
        if (p === tube) gl.drawElements(gl.TRIANGLES, index.length, gl.UNSIGNED_INT, 0); else gl.drawArrays(gl.TRIANGLES, 0, 3);
      }
      gl.bindVertexArray(null);
    },
  };
};
