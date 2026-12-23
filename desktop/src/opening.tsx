import { useEffect, useRef } from "react";
import shape from "../../branding/shape.json";
import { app } from "./app";
import arrival from "./sound/arrival.flac";
import arrivalFirst from "./sound/arrivalfirst.flac";
import departure from "./sound/departure.flac";

/** The launch screen, drawn from the numbers in branding. One groove draws the m, sways like a string
 * while the app loads, then runs out until only its last arch is left, and that arch opens onto the
 * app. The first launch also writes out the name. */

type Point = [number, number];
const M = shape, S = shape.score;
const PATIENCE = 2.5;
const clamp = (x: number) => Math.min(Math.max(x, 0), 1);
/** Starts and stops without a visible edge. */
const smooth = (x: number) => { const v = clamp(x); return v * v * v * (v * (6 * v - 15) + 10); };
const mix = (a: number, b: number, t: number) => a + (b - a) * t;

function arc(x: number, y: number, r: number, from: number, to: number, out: Point[], pieces = 72) {
  for (let i = 0; i <= pieces; i++) {
    const a = (mix(from, to, i / pieces) * Math.PI) / 180;
    out.push([x + r * Math.cos(a), y + r * Math.sin(a)]);
  }
  return out;
}

/** One line of the m, and how much of it lies before the last arch. */
function groove(shift: number, sway: number[], fall: number): [Point[], number] {
  const turn = M.turn, x = 512 - 3 * turn;
  const first = M.crown + turn + sway[1], last = M.crown + turn + sway[3];
  const bowl = M.foot - turn + sway[2], near = M.foot + sway[0], far = M.foot + sway[4] + fall;
  const wide = turn + shift, tight = turn - shift;
  const line: Point[] = [[x - shift, near]];
  arc(x + turn, first, wide, 180, 360, line);
  arc(x + 3 * turn, bowl, tight, 180, 0, line);
  arc(x + 5 * turn, last, wide, 180, 360, line);
  line.push([x + 6 * turn + shift, far]);
  const before = near - first + Math.PI * wide + bowl - first + Math.PI * tight;
  return [line, before / (before + bowl - last + Math.PI * wide + far - last)];
}

function arch(x: number, r: number, spring: number, near: number, far: number) {
  const line = arc(x, spring, r, 180, 360, [[x - r, near]]);
  line.push([x + r, far]);
  return line;
}

/** A letter's stroke: its first point, then lines (two numbers) and curves (six). */
function written(parts: number[][]): Point[] {
  const line: Point[] = [];
  for (const p of parts) {
    if (p.length === 2) { line.push([p[0], p[1]]); continue; }
    const [x, y] = line[line.length - 1];
    for (let i = 1; i <= 14; i++) {
      const t = i / 14, u = 1 - t;
      const at = (a: number, b: number, c: number, d: number) => u * u * u * a + 3 * u * u * t * b + 3 * u * t * t * c + t * t * t * d;
      line.push([at(x, p[0], p[2], p[4]), at(y, p[1], p[3], p[5])]);
    }
  }
  return line;
}

/** The part of a line between two shares of its length. */
function trimmed(line: Point[], from: number, to: number): Point[] {
  if (from <= 0 && to >= 1) return line;
  const lengths = line.slice(1).map((p, i) => Math.hypot(p[0] - line[i][0], p[1] - line[i][1]));
  const whole = lengths.reduce((a, b) => a + b, 0), start = from * whole, end = to * whole, kept: Point[] = [];
  let walked = 0;
  lengths.forEach((length, i) => {
    const a = walked, b = (walked += length);
    if (!length || b <= start || a >= end) return;
    const at = (d: number): Point => { const t = clamp((d - a) / length); return [mix(line[i][0], line[i + 1][0], t), mix(line[i][1], line[i + 1][1], t)]; };
    if (!kept.length) kept.push(at(start));
    kept.push(at(Math.min(end, b)));
  });
  return kept;
}

const lastArch = 512 + 2 * M.turn, spring = M.crown + M.turn;
const letters = (M.letters as number[][][][]).map((letter) => letter.map(written));

const score = (first: boolean) => ({
  settled: first ? S.settledFirst : S.settled, rest: first ? S.restFirst : S.rest,
  lead: first ? S.lead : 0, exit: (first ? S.lead : 0) + S.leaveTime,
});

/** Moves the five ends and turns of the groove, from the left, like one string. */
function lift(part: number, t: number, rest: number) {
  const since = t - S.drawn - part * 0.07;
  let y = since > 0 ? -Math.sin(Math.min(since * 6.2, 2 * Math.PI)) * Math.exp(-2.6 * since) * 58 : 0;
  const waited = t - rest;
  if (waited > 0) y -= 26 * smooth(waited / 0.6) * (1 - Math.cos(waited * 6.6 - part * 0.6));
  return y * (part === 0 || part === 4 ? 1 : 0.65);
}

function draw(ctx: CanvasRenderingContext2D, width: number, height: number, first: boolean, time: number, leave: number | null) {
  const { rest, lead } = score(first), still = time === Infinity, t = still ? 60 : time;
  const away = Math.max(0, (leave ?? 0) - lead), opened = clamp((away - S.openFrom) / (S.leaveTime - S.openFrom)) ** 2;
  const wordWidth = M.wordRight - M.left;
  const big = Math.min(width * 0.55, height * 0.46, 300) / (M.right - M.left);
  const small = Math.min(width * 0.78, height * 0.9, 480) / wordWidth;
  const gathered = first ? (still ? 1 : smooth((t - S.gather) / 0.62)) : 0, named = gathered * (1 - smooth(away / 0.42));
  let scale = mix(big, small, named);
  const focus = [512 + (M.left + wordWidth / 2 - 512) * named, 512];
  if (leave !== null) {
    // Towards the last arch, then through it.
    focus[0] = mix(focus[0], lastArch, smooth(away / 0.5));
    focus[1] = mix(focus[1], spring, smooth(opened * 1.6));
    const doorway = M.turn - M.pitch - M.line / 2;
    scale *= Math.exp(Math.log(((Math.hypot(width, height) / 2 / doorway) * 1.12) / scale) * opened);
  }
  const put = ([x, y]: Point): Point => [width / 2 + (x - focus[0]) * scale, height / 2 + (y - focus[1]) * scale];
  const trace = (line: Point[]) => { ctx.beginPath(); line.forEach((p, i) => ctx[i ? "lineTo" : "moveTo"](...put(p))); };

  const fall = 1700 * clamp((away - 0.2) / 0.38) ** 2.4;
  // Once only the last arch is left, its near legs catch up with the far ones.
  const bowl = M.foot - M.turn, near = mix(bowl, M.foot + fall, smooth((away - S.runOut) / 0.14));
  const door = smooth((away - 0.42) / 0.13);

  ctx.clearRect(0, 0, width, height);
  const [c0, c1, c2] = M.colours.night, reach = Math.max(width, height), drift = (still ? 1 : t) * 0.8;
  ctx.fillStyle = c1;
  ctx.fillRect(0, 0, width, height);
  const light = (tone: string, x: number, y: number, r: number) => {
    const g = ctx.createRadialGradient(width * x, height * y, 0, width * x, height * y, r);
    g.addColorStop(0, tone);
    g.addColorStop(1, tone + "00");
    ctx.globalAlpha = still ? 1 : smooth(t / 0.8);
    ctx.fillStyle = g;
    ctx.fillRect(0, 0, width, height);
    ctx.globalAlpha = 1;
  };
  light(c0, 0.08 + 0.1 * Math.sin(drift), 0.02 + 0.05 * Math.cos(drift), reach * 0.72);
  light(c2, 0.95 - 0.12 * Math.sin(drift * 0.8), 1 - 0.05 * Math.cos(drift), reach * 0.82);
  if (door > 0) {
    ctx.globalCompositeOperation = "destination-out";
    ctx.fillStyle = "#000";
    trace(arch(lastArch, (M.turn - M.pitch) * door, spring, near, near));
    ctx.fill();
    ctx.globalCompositeOperation = "source-over";
  }

  const span = M.right + (M.wordRight - M.right) * gathered * (1 - smooth(away / 0.3));
  const ink = ctx.createLinearGradient(...put([M.left, M.top]), ...put([span, M.base]));
  M.colours.glow.forEach((tone, i) => ink.addColorStop(i / 2, tone));
  ctx.strokeStyle = ink;
  ctx.lineWidth = M.line * scale;
  ctx.lineCap = ctx.lineJoin = "round";
  const gone = smooth(away / S.runOut);
  const sway = [0, 1, 2, 3, 4].map((part) => (still ? 0 : lift(part, t, rest) * (1 - gone)));
  [M.pitch, 0, -M.pitch].forEach((shift, i) => {
    if (gone >= 1) { trace(arch(lastArch, M.turn + shift, spring, near, M.foot + fall)); ctx.stroke(); return; }
    const drawn = still ? 1 : smooth((t - S.begin - i * 0.06) / (S.drawn - S.begin + 0.1));
    if (drawn < 0.001) return;
    const [line, tail] = groove(shift, sway, fall);
    trace(trimmed(line, tail * gone, drawn));
    ctx.stroke();
  });
  if (first) letters.forEach((letter, i) => letter.forEach((line, n) => {
    const drawn = still ? 1 : smooth((t - S.write - i * S.letterStep - n * S.strokeStep) / S.letterTime);
    // Leaving plays it backwards, from the last letter.
    const kept = drawn * (1 - smooth(((leave ?? 0) - (4 - i) * 0.02) / 0.2));
    if (kept > 0.001) { trace(trimmed(line, 0, kept)); ctx.stroke(); }
  }));
}

/** The launch sound: one part while the logo draws, one while it opens. */
class Sound {
  private ctx = new AudioContext({ latencyHint: "interactive" });
  private parts: Promise<AudioBuffer>[];
  private gain = this.ctx.createGain();
  private started: (number | null)[] = [null, null];
  constructor(first: boolean) {
    this.gain.connect(this.ctx.destination);
    this.parts = [first ? arrivalFirst : arrival, departure].map(async (file) => this.ctx.decodeAudioData(await (await fetch(file)).arrayBuffer()));
  }
  /** Both parts are decoded, so neither starts late. */
  ready = () => Promise.all(this.parts);
  async play(part: 0 | 1) {
    const source = this.ctx.createBufferSource();
    source.buffer = await this.parts[part];
    source.connect(part ? this.ctx.destination : this.gain);
    source.start();
    this.started[part] = this.ctx.currentTime;
    if (!part) return;
    this.gain.gain.setTargetAtTime(0.35, this.ctx.currentTime, 0.2);
    // The last bell rings on after the launch screen is gone.
    source.onended = () => void this.ctx.close();
  }
  /** The moment being heard, for the picture to follow. */
  heard(part: 0 | 1) {
    const from = this.started[part];
    return from === null || this.ctx.state !== "running" ? null : this.ctx.currentTime - from - (this.ctx.outputLatency || 0);
  }
}

export function Opening({ first, built, done }: { first: boolean; built: () => void; done: () => void }) {
  const canvas = useRef<HTMLCanvasElement>(null);
  useEffect(() => {
    const view = canvas.current!, ctx = view.getContext("2d")!, part = score(first);
    const size = () => { const ratio = devicePixelRatio; view.width = innerWidth * ratio; view.height = innerHeight * ratio; ctx.setTransform(ratio, 0, 0, ratio, 0, 0); };
    size();
    addEventListener("resize", size);
    let frame = 0, ended = false;
    const finish = () => { if (!ended) { ended = true; done(); } };
    const frozen = app.test?.startsWith("opening") ? Number(app.test.split(":")[1]) : null;
    if (frozen !== null) {
      // A single moment, for looking at it closely: negative numbers are moments of leaving.
      draw(ctx, innerWidth, innerHeight, first, frozen < 0 ? part.rest : frozen, frozen < 0 ? -frozen : null);
      if (frozen < 0) built();
    } else if (matchMedia("(prefers-reduced-motion: reduce)").matches) {
      draw(ctx, innerWidth, innerHeight, first, Infinity, null);
      built();
      setTimeout(() => { view.animate({ opacity: [1, 0] }, { duration: 250, fill: "forwards" }).onfinish = finish; }, 700);
    } else {
      const sound = app.settings.launchSound ? new Sound(first) : null;
      let time = 0, leave: number | null = null, last = 0, complete = false, calm = 0, hurried = false;
      const hurry = () => { hurried = true; };
      view.addEventListener("pointerdown", hurry);
      const tick = (at: number) => {
        const gap = last ? (at - last) / 1000 : 0, step = Math.min(gap, 0.1);
        last = at;
        // Close the distance to what is being heard within a tenth of a second.
        const follow = (value: number, heard: number | null | undefined) => value + (heard == null ? 0 : (heard - value) * Math.min(1, gap * 9));
        if (leave !== null) {
          leave = follow(leave + step, sound?.heard(1));
          if (leave >= part.exit) return finish();
        } else {
          time = follow(time + step, sound?.heard(0));
          if (!complete && time >= part.settled) { complete = true; built(); }
          else if (complete) {
            // The app is loading behind the logo. Wait until it stops holding up frames.
            calm = gap < 0.034 ? calm + 1 : 0;
            if ((time >= part.rest || hurried) && (calm >= 8 || time >= part.rest + 1) || time >= part.rest + PATIENCE) { leave = 0; void sound?.play(1); }
          }
        }
        draw(ctx, innerWidth, innerHeight, first, time, leave);
        frame = requestAnimationFrame(tick);
      };
      draw(ctx, innerWidth, innerHeight, first, 0, null);
      const begin = () => { if (!ended) { void sound?.play(0); frame = requestAnimationFrame(tick); } };
      // Never hold the launch up for its sound.
      void Promise.race([sound?.ready(), new Promise((go) => setTimeout(go, 400))]).then(begin, begin);
    }
    return () => { ended = true; cancelAnimationFrame(frame); removeEventListener("resize", size); };
  }, [first]);
  return <canvas ref={canvas} className="opening" aria-label="Musyca" role="img" />;
}
