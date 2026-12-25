// Everything that moves on the page: how it scrolls, the flight through the glass, the live app that
// shows what it does, and the groove to play. shape.js comes from branding/brand.py.
"use strict";
(() => {
  const M = window.MUSYCA, S = M.score, page = document.documentElement;
  const still = matchMedia("(prefers-reduced-motion: reduce)").matches;
  const $ = (what, from = document) => from.querySelector(what), $$ = (what, from = document) => [...from.querySelectorAll(what)];
  const clamp = (x, low = 0, high = 1) => Math.min(Math.max(x, low), high);
  // Starts and stops without a visible edge
  const smooth = (x) => { const v = clamp(x); return v * v * v * (v * (6 * v - 15) + 10); };
  const mix = (a, b, t) => a + (b - a) * t;
  const rad = Math.PI / 180;

  // ---- Lines

  const arc = (x, y, r, from, to, out, pieces = 72) => {
    for (let i = 0; i <= pieces; i++) {
      const a = mix(from, to, i / pieces) * rad;
      out.push([x + r * Math.cos(a), y + r * Math.sin(a)]);
    }
    return out;
  };

  /** One line of the m, and how much of it lies before the last arch */
  function groove(shift, sway, fall) {
    const turn = M.turn, x = 512 - 3 * turn;
    const first = M.crown + turn + sway[1], last = M.crown + turn + sway[3];
    const bowl = M.foot - turn + sway[2], near = M.foot + sway[0], far = M.foot + sway[4] + fall;
    const wide = turn + shift, tight = turn - shift;
    const line = [[x - shift, near]];
    arc(x + turn, first, wide, 180, 360, line);
    arc(x + 3 * turn, bowl, tight, 180, 0, line);
    arc(x + 5 * turn, last, wide, 180, 360, line);
    line.push([x + 6 * turn + shift, far]);
    const before = near - first + Math.PI * wide + bowl - first + Math.PI * tight;
    const after = bowl - last + Math.PI * wide + far - last;
    return [line, before / (before + after)];
  }

  function arch(x, r, spring, near, far) {
    const line = arc(x, spring, r, 180, 360, [[x - r, near]]);
    line.push([x + r, far]);
    return line;
  }

  /** A letter's stroke: its first point, then lines (two numbers) and curves (six) */
  function written(parts) {
    const line = [];
    for (const p of parts) {
      if (p.length === 2) { line.push(p); continue; }
      const [x, y] = line[line.length - 1];
      for (let i = 1; i <= 14; i++) {
        const t = i / 14, u = 1 - t;
        const at = (a, b, c, d) => u * u * u * a + 3 * u * u * t * b + 3 * u * t * t * c + t * t * t * d;
        line.push([at(x, p[0], p[2], p[4]), at(y, p[1], p[3], p[5])]);
      }
    }
    return line;
  }

  // ---- The name in the bar

  const NS = "http://www.w3.org/2000/svg";
  const make = (name, attributes, parent) => {
    const node = document.createElementNS(NS, name);
    for (const key in attributes) node.setAttribute(key, attributes[key]);
    parent?.append(node);
    return node;
  };
  const flat = [0, 0, 0, 0, 0], drawn = [...[M.pitch, 0, -M.pitch].map((shift) => groove(shift, flat, 0)[0]), ...M.letters.flat().map(written)];
  const xs = drawn.flat().map((p) => p[0]), rim = M.line / 2, leftmost = Math.min(...xs) - rim, name = make("svg", { viewBox: `${leftmost} ${M.top - rim} ${Math.max(...xs) + rim - leftmost} ${M.wordLow - M.top + rim}`, "aria-hidden": "true" });
  drawn.forEach((line) => make("path", { d: line.map((p, k) => `${k ? "L" : "M"}${p[0].toFixed(1)} ${p[1].toFixed(1)}`).join(""), "stroke-width": M.line }, name));
  $(".brand").replaceChildren(name);

  // ---- Canvas housekeeping: sharp at any size, and only drawn while on screen

  function screen(canvas, draw) {
    const ctx = canvas.getContext("2d");
    let width = 0, height = 0, shown = false, asked = 0;
    const frame = (now) => {
      asked = 0;
      if (!width) return;
      const more = draw(ctx, width, height, now / 1000);
      if (more && shown) ask();
    };
    const ask = () => { asked ||= requestAnimationFrame(frame); };
    new ResizeObserver(() => {
      const ratio = Math.min(devicePixelRatio || 1, 2);
      width = canvas.clientWidth; height = canvas.clientHeight;
      canvas.width = Math.round(width * ratio); canvas.height = Math.round(height * ratio);
      ctx.setTransform(ratio, 0, 0, ratio, 0, 0);
      ask();
    }).observe(canvas);
    new IntersectionObserver(([entry]) => { shown = entry.isIntersecting; if (shown) ask(); }).observe(canvas);
    return ask;
  }

  // ---- Sound, only ever after a click

  let audio = null, hall = null, loud = false;
  function sound() {
    if (!audio) {
      audio = new (window.AudioContext || window.webkitAudioContext)();
      hall = audio.createConvolver();
      const n = Math.floor(audio.sampleRate * 1.6), room = audio.createBuffer(2, n, audio.sampleRate);
      for (let c = 0; c < 2; c++) {
        const data = room.getChannelData(c);
        for (let i = 0; i < n; i++) data[i] = (Math.random() * 2 - 1) * Math.exp(-3.6 * i / audio.sampleRate) * 0.12;
      }
      hall.buffer = room;
      hall.connect(audio.destination);
    }
    if (audio.state === "suspended") audio.resume();
    return audio;
  }

  /** The soft bell of the launch sound */
  function pluck(pitch, pan, strength) {
    if (!loud || !audio) return;
    const now = audio.currentTime, out = audio.createGain(), side = audio.createStereoPanner();
    side.pan.value = pan; out.connect(side); side.connect(audio.destination); side.connect(hall);
    [[1, 1, 1.5], [2, 0.28, 0.8], [3, 0.1, 0.45]].forEach(([part, level, ring]) => {
      const tone = audio.createOscillator(), gain = audio.createGain();
      tone.frequency.value = pitch * part;
      gain.gain.setValueAtTime(0, now);
      gain.gain.linearRampToValueAtTime(level * strength * 0.16, now + 0.008);
      gain.gain.setTargetAtTime(0, now + 0.008, ring / 4);
      tone.connect(gain); gain.connect(out); tone.start(now); tone.stop(now + ring * 1.6);
    });
  }

  // ---- Scrolling. A wheel moves in steps, so the page glides after it. A finger already glides

  const glides = !still && matchMedia("(pointer: fine)").matches;
  let at = scrollY, aim = at, gliding = false, trip = null;
  const end = () => page.scrollHeight - innerHeight;
  if (glides) addEventListener("wheel", (event) => {
    if (event.ctrlKey || event.shiftKey || Math.abs(event.deltaX) > Math.abs(event.deltaY)) return;
    event.preventDefault();
    trip = null;
    if (!gliding) aim = at = scrollY;
    aim = clamp(aim + event.deltaY * [1, 20, innerHeight][event.deltaMode], 0, end());
    gliding = true;
  }, { passive: false });
  // The keyboard, the scroll bar and the browser itself go first
  addEventListener("scroll", () => { if (Math.abs(scrollY - at) > 2.5) { at = aim = scrollY; gliding = false; trip = null; } }, { passive: true });
  function travel(to) {
    const from = scrollY, goal = clamp(to, 0, end());
    if (still) return scrollTo(0, goal);
    trip = { from, goal, begun: performance.now(), length: clamp(Math.abs(goal - from) / innerHeight * 260 + 700, 800, 2200) };
    at = from; gliding = false;
  }
  function glide(ms, dt) {
    if (trip) {
      const k = clamp((ms - trip.begun) / trip.length), e = k < 0.5 ? 4 * k * k * k : 1 - (-2 * k + 2) ** 3 / 2;
      at = aim = mix(trip.from, trip.goal, e);
      if (k >= 1) trip = null;
    } else if (gliding) {
      at += (aim - at) * (1 - Math.exp(-dt * 9.5));
      if (Math.abs(aim - at) < 0.4) { at = aim; gliding = false; }
    } else return;
    scrollTo({ top: at, behavior: "instant" });
  }

  // ---- The shot, in screens from the top: the flight, the whole app, and then what it does

  const FLIGHT = 1.45, ASIDE = [1.72, 2.3], FIRST = 2.3, EACH = 0.78;
  const show = $(".show"), stage = $(".stage"), pane = $(".pane"), front = $(".front"), frame = $(".screen"), caption = $(".caption"), column = $(".column"), speaker = $(".sound"), app = $("iframe", frame);
  const steps = $$(".column li"), glows = $$(".glow i"), names = ["rest", ...steps.map((it) => it.dataset.step)];
  const stop = (i) => show.offsetTop + innerHeight * (FIRST + EACH * (i + 0.42));
  const glass = window.musycaGlass?.(pane, [1, 2, 3, 4, 5, 6, 7, 8].map((i) => `shots/cover-${i}.webp`)) ?? null;
  const pointer = { x: 0, y: 0, tx: 0, ty: 0 };
  addEventListener("pointermove", (event) => { if (event.pointerType === "mouse") { pointer.tx = event.clientX / innerWidth * 2 - 1; pointer.ty = 1 - event.clientY / innerHeight * 2; } }, { passive: true });
  let quality = Math.min(devicePixelRatio || 1, 1.75), slow = 0, lit = null, began = null;
  function fit() {
    if (!glass) return;
    const most = Math.sqrt(3.4e6 / (pane.clientWidth * pane.clientHeight || 1)), ratio = Math.min(quality, most);
    const width = Math.round(pane.clientWidth * ratio), height = Math.round(pane.clientHeight * ratio);
    if (pane.width !== width || pane.height !== height) { pane.width = width; pane.height = height; }
  }
  /** Without movement one frame is enough. Browsers forget a frame that is drawn once, so it stays as a picture */
  function keep() {
    if (lit == null) return;
    fit(); fly(60, 0, 0);
    pane.style.background = `url(${pane.toDataURL("image/webp", 0.9)}) 0 0 / 100% 100%`;
    pane.width = pane.height = 1;
  }
  if (glass) { new ResizeObserver(still ? keep : fit).observe(pane); glass.ready.then(() => { lit = performance.now() / 1000; if (still) keep(); }); }
  else pane.classList.add("flat");

  /** t runs from the page's top to the app behind the glass */
  function fly(now, t, dt) {
    const wide = pane.clientWidth / (pane.clientHeight || 1);
    // The logo above the words: its size follows the smaller side
    const view = Math.max(12.4, 8.6 / wide), far = view / 2 / glass.tan, from = [0, -view * 0.2, far], door = [1.92, 0.42];
    const k = smooth(t * 0.94), turn = smooth(t * 1.2), close = far * (0.045 / far) ** (k * k * (3 - 2 * k) * 0.35 + k * 0.65), free = 1 - turn, drift = still ? 0 : 1;
    pointer.x += (pointer.tx - pointer.x) * (1 - Math.exp(-dt * 2.6)); pointer.y += (pointer.ty - pointer.y) * (1 - Math.exp(-dt * 2.6));
    const x = mix(from[0], door[0], turn), y = mix(from[1], door[1], turn), swing = [(pointer.x * 0.7 + Math.sin(now * 0.24) * 0.25 * drift) * free, (pointer.y * 0.35 + Math.cos(now * 0.2) * 0.12 * drift) * free];
    const since = still ? 9 : now - began;
    glass.draw({
      eye: [x + swing[0], y + swing[1], close], to: [x + swing[0] * 0.3, y + swing[1] * 0.3, 0], time: now, lamp: [mix(pointer.x * 2.2 + Math.sin(now * 0.3) * 0.6 * drift, door[0], turn), 0.6 + pointer.y * 0.8 * free],
      lit: smooth(since / 1.6), grow: smooth((since - S.begin) / 1.9), door: smooth((t - 0.30) / 0.24), part: smooth((t - 0.10) / 0.8),
    });
  }

  // ---- The live app. It starts behind the glass while nobody sees it, and then shows each thing itself

  const load = (it) => { if (it.dataset.src) { it.src = it.dataset.src; delete it.dataset.src; } };
  const parts = $(".parts iframe");
  /** Starting an app takes a moment that a scroll would show, so it waits until the page rests. It waits
   * no longer once the reader is close. */
  let moved = 0;
  addEventListener("scroll", () => { moved = performance.now(); }, { passive: true });
  addEventListener("pointermove", () => { moved = Math.max(moved, performance.now() - 500); }, { passive: true });
  function settled(run) {
    const near = parts.getBoundingClientRect().top < innerHeight * 1.6;
    if (near || performance.now() - moved > 1200) run(); else setTimeout(() => settled(run), 250);
  }
  let live = null, step = -1, asked = 0, busy = false;

  // On a phone it is the phone app: a picture of each thing, taken in the app itself
  const narrow = matchMedia("(max-width: 60rem) and (min-height: 30.01rem), (max-aspect-ratio: 1/1)"), hand = $(".hand"), phone = /Android/.test(navigator.userAgent) ? "android" : "iphone";
  frame.classList.add(phone);
  if (phone === "android") $("source", frame).srcset = "shots/android-rest.webp";
  let views = null;
  const pictures = {
    step(name) { hand.querySelectorAll("img").forEach((it) => it.classList.toggle("now", it.dataset.view === name)); },
    rest() {},
  };
  function shoot() {
    $("picture img", frame).alt = "The library of Musyca on a phone";
    views ??= names.map((name) => {
      const view = new Image(); view.src = `shots/${phone}-${name}.webp`; view.alt = ""; view.decoding = "async"; view.dataset.view = name;
      hand.append(view); return view;
    });
    pictures.step(names[Math.max(step, 0)]);
  }
  const onStage = () => narrow.matches ? views && pictures : live;

  const begin = () => settled(() => {
    if (narrow.matches) { shoot(); settled(() => load(parts)); return; }
    if (!app.dataset.src) return;
    load(app);
    const look = setInterval(() => {
      const inside = app.contentWindow;
      if (!inside?.musycaShow || !inside.document.querySelector(".titlebar") || inside.document.querySelector(".opening")) return;
      clearInterval(look);
      live = inside.musycaShow; frame.classList.add("ready"); speaker.hidden = false; step = -1;
      live.pressed = (by) => { const key = $(`[data-key="${by}"]`); key.classList.add("down"); setTimeout(() => key.classList.remove("down"), 190); };
      live.onChange(() => speaker.setAttribute("aria-pressed", live.heard && live.playing));
      settled(() => load(parts));
    }, 200);
  });
  addEventListener("load", () => setTimeout(begin, still ? 0 : 1500));
  narrow.addEventListener("change", begin);
  /** Shows a step once the page has stayed with it for a moment */
  function perform(next, ms) {
    if (next !== asked) { asked = next; perform.since = ms; }
    const app = onStage();
    if (!app || next === step || ms - perform.since < 240) return;
    step = next;
    if (next < 0) app.rest(); else if (!frame.classList.contains("using")) void app.step(names[next]);
  }
  const use = $(".use");
  use.addEventListener("click", () => { frame.classList.add("using"); app.focus({ preventScroll: true }); });
  speaker.addEventListener("click", () => {
    if (!live) return;
    const on = !(live.heard && live.playing);
    live.sound(on);
    speaker.setAttribute("aria-pressed", on); $("span", speaker).textContent = on ? "Turn off the sound" : "Turn on the sound";
  });
  $$("[data-key]").forEach((key) => key.addEventListener("click", () => live?.key(Number(key.dataset.key))));
  steps.forEach((it, i) => $("button", it).addEventListener("click", () => { if (still) void onStage()?.step(names[i + 1]); else travel(stop(i)); }));

  // ---- One clock for all of it

  let sizes = null;
  function measure() {
    const width = innerWidth, high = stage.clientHeight, box = [frame.offsetWidth, frame.offsetHeight], tall = getComputedStyle(column).textAlign === "center" || $(".column h2").offsetParent === null && width / high < 1;
    if (tall) {
      // On a phone the app moves down, under the words
      const top = column.offsetTop + Math.max(...steps.map((it) => it.offsetHeight)) + 18, scale = clamp((high - top + 60) / box[1], 0.72, 1);
      sizes = { x: 0, y: top + box[1] * scale / 2 - (frame.offsetTop + box[1] / 2), scale };
    } else {
      const left = column.offsetLeft + column.offsetWidth + clamp(width * 0.04, 24, 72), right = Math.min(column.offsetLeft, width * 0.03), room = width - left - right, scale = Math.min(1, room / box[0]);
      sizes = { x: left + room / 2 - width / 2, y: 0, scale };
    }
  }
  if (!still) {
    let last = performance.now(), low = scrollY, hidden = false;
    new ResizeObserver(measure).observe(stage); measure(); document.fonts?.ready.then(measure);
    const set = (node, seen) => { node.style.opacity = seen.toFixed(3); node.style.visibility = seen < 0.01 ? "hidden" : "visible"; };
    const tick = (ms) => {
      requestAnimationFrame(tick);
      const now = ms / 1000, dt = Math.min((ms - last) / 1000, 0.1); last = ms;
      glide(ms, dt);
      const y = scrollY, high = innerHeight, v = (y - show.offsetTop) / high, shown = v * high < show.offsetHeight;

      // The bar steps aside while someone reads on, and comes back with the first move up
      if (Math.abs(y - low) > 6) { hidden = y > low && y > high * 0.6; low = y; }
      page.classList.toggle("away", hidden); page.classList.toggle("scrolled", y > high * 1.4);

      if (!shown) { perform(-1, ms); return; }
      const t = clamp(v / FLIGHT), words = 1 - smooth(t / 0.2), near = smooth((t - 0.30) / 0.66), aside = smooth((v - ASIDE[0]) / (ASIDE[1] - ASIDE[0]));
      set(front, words); front.style.transform = `translate3d(0, ${(-t * 34).toFixed(2)}vh, 0)`;
      frame.style.transform = `translate3d(${(sizes.x * aside).toFixed(2)}px, ${(sizes.y * aside).toFixed(2)}px, 0) scale(${(mix(0.72, 1, near) * mix(1, sizes.scale, aside)).toFixed(4)})`;
      frame.classList.toggle("aside", aside > 0.1);
      set(caption, smooth((t - 0.9) / 0.1) * (1 - smooth((v - ASIDE[0]) / 0.25)));
      set(column, smooth((v - ASIDE[0] - 0.22) / 0.4)); set(speaker, smooth((t - 0.9) / 0.1));

      if (!glass) pane.style.opacity = 1 - smooth((t - 0.15) / 0.3);
      else if (lit != null) {
        began ??= now;
        const gone = t > 0.985; pane.style.visibility = gone ? "hidden" : "";
        if (!gone) {
          fly(now, t, dt);
          // A slow graphics chip gets fewer pixels before it drops frames
          slow = dt > 0.026 ? slow + 1 : Math.max(0, slow - 0.5);
          if (slow > 24 && quality > 0.75) { quality = Math.max(0.75, quality * 0.8); slow = 0; fit(); }
        }
      }

      const place = v < FIRST - 0.35 ? 0 : 1 + clamp(Math.floor((v - FIRST) / EACH), 0, steps.length - 1);
      if (place !== busy) {
        busy = place; frame.classList.remove("using");
        steps.forEach((it, i) => it.classList.toggle("now", i === Math.max(place - 1, 0)));
        glows.forEach((it, i) => it.classList.toggle("now", i === place));
      }
      // The app is only asked to do something once it can be seen
      if (t > 0.5) perform(v * high > show.offsetHeight - high * 0.35 ? -1 : place, ms); else if (step > 0) perform(0, ms);
    };
    requestAnimationFrame(tick);
  } else load(parts);

  // Links on the page travel to their place
  document.addEventListener("click", (event) => {
    const link = event.target.closest?.("a[href^='#']");
    if (!link || event.metaKey || event.ctrlKey || still) return;
    const id = link.getAttribute("href").slice(1), target = document.getElementById(id);
    if (!target) return;
    event.preventDefault();
    travel(id === "top" ? 0 : id === "features" ? stop(0) : target.getBoundingClientRect().top + scrollY - (target.matches("section") ? 0 : 72));
    history.replaceState(null, "", id === "top" ? location.pathname + location.search : "#" + id);
    target.setAttribute("tabindex", "-1"); target.focus({ preventScroll: true });
  });
  // ...also when the address already names one
  if (!still && location.hash === "#features") addEventListener("load", () => scrollTo({ top: stop(0), behavior: "instant" }));

  // Headings and pictures arrive once, the first time they are seen
  if (!still) {
    const seen = new IntersectionObserver((entries) => entries.forEach((it) => { if (it.isIntersecting) { it.target.classList.add("in"); seen.unobserve(it.target); } }), { rootMargin: "0px 0px -12% 0px" });
    $$(".head > *, .line-up, .know h2, .notes > div, .systems-list li, .small-print p").forEach((it) => { it.classList.add("rise"); seen.observe(it); });
  }

  // ---- The groove to play. A touch sends a wave both ways along the line

  const strings = document.querySelector(".strings");
  const D = 293.66, notes = [0, 4, 7, 9, 12, 14, 16, 19, 21, 24];
  let run = [], waves = [], size = [0, 0];

  function lay(width, height) {
    size = [width, height];
    const unit = Math.min(height * 0.56 / 494, 0.9), turn = M.turn * unit, pitch = M.pitch * unit;
    const count = 2 * Math.ceil(width / (4 * turn)) + 2, x0 = width / 2 - count * turn;
    const top = height * 0.42 - 118 * unit, low = height * 0.42 + 118 * unit;
    run = [pitch, 0, -pitch].map((shift) => {
      const line = [];
      for (let i = 0; i < count; i++) {
        const x = x0 + (2 * i + 1) * turn, over = i % 2 === 0;
        arc(x, over ? top : low, over ? turn + shift : turn - shift, 180, over ? 360 : 0, line, 40);
      }
      // Even steps, so a wave travels at one speed
      const even = [], step = 7; let left = 0;
      for (let i = 1; i < line.length; i++) {
        const [ax, ay] = line[i - 1], [bx, by] = line[i], length = Math.hypot(bx - ax, by - ay);
        while (left < length) { even.push([mix(ax, bx, left / length), mix(ay, by, left / length)]); left += step; }
        left -= length;
      }
      return { line: even, width: M.line * unit, inside: false };
    });
  }

  const drawStrings = screen(strings, (ctx, width, height, now) => {
    if (size[0] !== width || size[1] !== height) lay(width, height);
    waves = waves.filter((wave) => now - wave.at < 2.6);
    ctx.clearRect(0, 0, width, height);
    const ink = ctx.createLinearGradient(0, 0, width, height);
    M.colours.glow.forEach((tone, i) => ink.addColorStop(i / 2, tone));
    ctx.strokeStyle = ink; ctx.lineCap = ctx.lineJoin = "round";
    run.forEach(({ line, width: thick }, i) => {
      const mine = waves.filter((wave) => wave.string === i);
      ctx.lineWidth = thick; ctx.beginPath();
      line.forEach(([x, y], n) => {
        let push = 0;
        for (const wave of mine) {
          const age = now - wave.at, spread = 9 + age * 16;
          for (const way of [-1, 1]) {
            const d = (n - wave.from - way * age * 70) / spread;
            if (Math.abs(d) < 3) push += Math.exp(-d * d) * Math.cos(d * 2.2 - age * 17) * wave.strength * Math.exp(-age * 2.1);
          }
        }
        if (push) {
          const a = line[Math.max(0, n - 1)], b = line[Math.min(line.length - 1, n + 1)], l = Math.hypot(b[0] - a[0], b[1] - a[1]) || 1;
          x -= (b[1] - a[1]) / l * push; y += (b[0] - a[0]) / l * push;
        }
        n ? ctx.lineTo(x, y) : ctx.moveTo(x, y);
      });
      ctx.stroke();
    });
    return waves.length > 0;
  });

  function touch(x, y, speed) {
    run.forEach((string, i) => {
      let best = Infinity, from = 0;
      string.line.forEach((p, n) => { const d = (p[0] - x) ** 2 + (p[1] - y) ** 2; if (d < best) { best = d; from = n; } });
      const inside = Math.sqrt(best) < string.width / 2 + 3;
      if (inside && !string.inside) {
        const strength = clamp(0.35 + speed / 60), across = clamp(x / size[0]);
        if (!still) waves.push({ string: i, from, at: performance.now() / 1000, strength: 12 * strength });
        if (waves.length > 24) waves.shift();
        pluck(D * 2 ** (notes[Math.min(9, Math.floor(across * 7) + i)] / 12), across * 1.4 - 0.7, strength);
        drawStrings();
      }
      string.inside = inside;
    });
  }
  let from = null;
  strings.addEventListener("pointermove", (event) => {
    const box = strings.getBoundingClientRect(), to = [event.clientX - box.left, event.clientY - box.top];
    const last = from ?? to, far = Math.hypot(to[0] - last[0], to[1] - last[1]), steps = Math.max(1, Math.ceil(far / 6));
    for (let i = 1; i <= steps; i++) touch(mix(last[0], to[0], i / steps), mix(last[1], to[1], i / steps), far);
    from = to;
  });
  strings.addEventListener("pointerdown", (event) => {
    if (!loud) hush();
    const box = strings.getBoundingClientRect();
    run.forEach((string) => { string.inside = false; });
    touch(event.clientX - box.left, event.clientY - box.top, 40);
    from = null;
  });
  strings.addEventListener("pointerleave", () => { from = null; run.forEach((string) => { string.inside = false; }); });

  const switcher = document.querySelector("[data-sound]");
  function hush() {
    loud = !loud;
    if (loud) sound();
    switcher.setAttribute("aria-pressed", loud);
    switcher.textContent = loud ? "Turn the sound off" : "Turn the sound on";
  }
  switcher.addEventListener("click", hush);

  // ---- The button that knows your computer

  const system = navigator.userAgentData?.platform || navigator.platform || "", agent = navigator.userAgent;
  const os = /android/i.test(agent) ? "android" : /iphone|ipod/i.test(agent) ? "iphone" : /mac/i.test(system) && navigator.maxTouchPoints < 2 ? "mac" : /win/i.test(system) ? "windows" : /linux/i.test(system) ? "linux" : null;
  if (os) {
    const row = $(`[data-os=${os}]`), file = $(".files a", row), own = $("[data-own]"), text = file.getAttribute("aria-label");
    for (const button of [$("[data-download]"), $(".button", own)]) { button.textContent = text; button.href = file.href; }
    $("span", own).textContent = $("p", row).firstChild.textContent.replace(/\. $/, ""); own.hidden = false;
  }
})();
