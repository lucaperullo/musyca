import { app } from "../app";
import { online } from "../model";
import { bridge, catalogue, engine, house, tracks } from "./bridge";

/** The website shows what the app does by letting the app do it. Each step is a few of its own calls,
 * and the next step stops the one before. */

const wait = (ms: number) => new Promise((done) => setTimeout(done, ms));
let turn = 0;
/** What nobody chose by hand must not take the keyboard, or move the page the app is in. */
let driven = false;
const focus = HTMLElement.prototype.focus;
HTMLElement.prototype.focus = function (options) { if (!driven) focus.call(this, options); };

const element = <T extends HTMLElement>(what: string) => document.querySelector<T>(what);
const sound = (app as unknown as { audio: HTMLAudioElement }).audio;
sound.muted = true;
/** The home plays in another room. It is only heard while the page listens to it. */
app.subscribe(() => { house.speakers.muted = sound.muted || !app.shared; });

function type(text: string) {
  const input = element<HTMLInputElement>(".search input");
  if (!input) return;
  Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value")!.set!.call(input, text);
  input.dispatchEvent(new Event("input", { bubbles: true }));
}
const press = (label: string, inside: string) => [...document.querySelectorAll<HTMLElement>(inside + " button")].find((it) => it.textContent?.trim() === label && it.offsetParent)?.click();

/** Plays without opening the player, at a place in the song. */
async function play(index: number, at = 0) {
  if (app.current?.key !== tracks[index].key) await app.play(tracks[index], tracks, false);
  else if (!app.playing) app.toggle();
  // A place in the song exists once its length is known
  for (let i = 0; at && sound.readyState < 1 && i < 40; i++) await wait(50);
  if (at) app.seek(at);
}

const steps: Record<string, (current: () => boolean) => Promise<void>> = {
  async rest() {
    app.go("library");
    await play(0);
  },
  async search(current) {
    app.go("search");
    await wait(450);
    type("");
    for (const part of ["h", "ha", "har", "harb", "harbo", "harbour"]) {
      if (!current()) return;
      type(part);
      await wait(110);
    }
    await wait(1100);
    if (current()) await app.play(online(catalogue[0]), catalogue.slice(0, 4).map(online), false);
  },
  async files(current) {
    app.go("library");
    if (app.tracks.length < tracks.length) return;
    // The songs come in again, one after the other
    const own = [...tracks];
    app.tracks = own.slice(0, 2);
    app.emit();
    for (let i = 3; i <= own.length; i++) {
      await wait(230);
      if (!current()) break;
      app.tracks = own.slice(0, i);
      app.busy = `Importing ${i} of ${own.length}`;
      app.emit();
    }
    app.tracks = own;
    await wait(500);
    app.busy = null;
    app.emit();
  },
  async lyrics(current) {
    await play(0, 28.4);
    app.go(app.tab);
    app.expand(true);
    await wait(60);
    if (!current()) return;
    press("Lyrics", ".now-playing.desk .side");
    if (!element(".phone .lyrics")) element(".now-playing.phone [aria-label='Karaoke']")?.click();
  },
  async discover() {
    app.go("discover");
  },
  async mixes(current) {
    app.go("library");
    await wait(900);
    if (!current()) return;
    app.go("library", { kind: "mix", id: "artist:nightferry" });
    await wait(1900);
    if (!current()) return;
    app.open({ kind: "new", songs: [] });
    // Two that fit by hand, and then the rest at once
    for (const pick of [0, 1]) {
      await wait(1300 - pick * 300);
      if (!current()) return;
      element(".ideas .pick-row:not(:disabled)")?.click();
    }
    await wait(1500);
    if (current()) element(".ideas .heading button")?.click();
  },
  async home(current) {
    if (app.playing) app.toggle();
    app.go("library");
    house.near = true;
    await (app as unknown as { lookForHomes(): Promise<void> }).lookForHomes();
    await wait(1700);
    if (!current() || !app.homes.length) return;
    await app.join(app.homes[0]);
    await wait(3400);
    if (current()) app.select("here");
  },
  async sleep(current) {
    await play(5, 6);
    app.go(app.tab);
    app.expand(true);
    await wait(80);
    press("Queue", ".now-playing.desk .side");
    if (element(".phone .lyrics")) element(".now-playing.phone [aria-label='Karaoke']")?.click();
    await wait(900);
    if (!current()) return;
    app.open({ kind: "timer" });
    await wait(1900);
    if (!current()) return;
    app.setSleep(Date.now() + 30 * 60_000);
    app.open(null);
  },
  async keys(current) {
    app.go("library");
    await play(2);
    for (const by of [1, 1]) {
      await wait(1700);
      if (!current()) return;
      api.pressed(by);
      api.key(by);
    }
  },
};

const api = {
  /** Shows one thing the app does. */
  async step(name: string) {
    const mine = ++turn;
    driven = true;
    if (name !== "sleep") app.setSleep("off");
    try {
      if (app.home) { await app.unpair(); app.dismiss(); }
      await steps[name]?.(() => mine === turn);
    } finally {
      await wait(600);
      if (mine === turn) driven = false;
    }
  },
  /** One of the keyboard's media keys: -1, 0 or 1. */
  key(by: number) { if (by) void (by > 0 ? app.next() : app.previous()); else app.toggle(); },
  /** The page draws the keys. */
  pressed: (_by: number) => {},
  /** Browsers only allow sound after a click. Until then the app plays without it. */
  sound(on: boolean) {
    sound.muted = engine.muted = !on;
    house.speakers.muted = !on || !app.shared;
    if (on && !app.playing) app.toggle(); else bridge.playing(app.playing);
  },
  get heard() { return !sound.muted; },
  get playing() { return app.playing; },
  /** Nothing moves while nobody sees it. */
  rest() { turn++; driven = false; if (app.playing) app.toggle(); },
  onChange: (hear: () => void) => app.subscribe(hear),
};
export type Show = typeof api;
Object.assign(window, { musycaShow: api });
