import { useSyncExternalStore } from "react";
import { taste } from "./discover";
import { lines as lay, parse } from "./lyrics";
import {
  artwork, files, online, reason, shuffled, system,
  type CoreEvent, type Home, type Playlist, type Room, type Track, type Video, type Word,
} from "./model";

/** Everything Musyca is doing, in one place. Screens read it through `useApp` and call its methods.
 * The rules are the phone apps': one queue, played here or by the home server it is paired with. */

export type Tab = "library" | "discover" | "favourites" | "search";
export type Route = "automatic" | "home" | "here";
export type Repeat = "off" | "queue" | "song";
export type Sleep = "off" | "song" | number;
export type Notice = { id: number; title: string; detail?: string; icon?: string; cover?: Track; action?: string; run?: () => void };
export type Sheet =
  | { kind: "settings" } | { kind: "new"; songs: Track[] } | { kind: "choose"; song: Track } | { kind: "edit"; id: string }
  | { kind: "add"; id: string } | { kind: "queue" } | { kind: "finder" } | { kind: "timer" }
  /** `back` is the sheet the question came from. */
  | { kind: "ask"; title: string; action: string; run: () => void; back?: Sheet };
/** Where the library is: its front, all playlists, or one of them. */
export type Place = { kind: "songs" } | { kind: "playlists" } | { kind: "playlist"; id: string };

type HeartEdit = { id: string; song: Track; liked: boolean };
type Hearts = { songs: Track[]; version: number; aliases: Record<string, string> | null; pending: HeartEdit[] };
type Shelf = { listener: string; lists: Playlist[]; dirty: string[]; deleted: string[] };
type Lyrics = { lrc?: string; duration?: number; words?: Word[]; plain?: string };

const defaults = {
  launchSound: true, showQueue: true, continuous: true, newArtists: false, sharedNotices: true, offlineNotices: true,
  volume: 1, openedBefore: false,
  /** How the panes look. Solid ones cost the graphics chip nothing. */
  glass: "clear" as "clear" | "frosted" | "solid",
  colours: true, lyricsSize: "medium" as "small" | "medium" | "large", lyricsOnline: true,
};
export type Settings = typeof defaults;

const now = () => performance.now() / 1000;
/** What a home server may be told about a song: only what the phone apps send. */
const wire = ({ key, remote, title, artist, ext, seconds, video }: Track) => ({ key, remote: remote ?? undefined, title, artist, ext, seconds, video: video ?? undefined });

/** Ten quiet seconds. The system's media keys and controls follow a playing element, and YouTube's
 * audio comes from the playback engine instead. */
function silence() {
  const rate = 8000, size = rate * 10, bytes = new Uint8Array(44 + size).fill(128), view = new DataView(bytes.buffer);
  const word = (at: number, text: string) => [...text].forEach((c, i) => view.setUint8(at + i, c.charCodeAt(0)));
  word(0, "RIFF"); view.setUint32(4, 36 + size, true); word(8, "WAVEfmt "); view.setUint32(16, 16, true);
  view.setUint16(20, 1, true); view.setUint16(22, 1, true); view.setUint32(24, rate, true); view.setUint32(28, rate, true);
  view.setUint16(32, 1, true); view.setUint16(34, 8, true); word(36, "data"); view.setUint32(40, size, true);
  return URL.createObjectURL(new Blob([bytes], { type: "audio/wav" }));
}

class Musyca {
  ready = false;
  platform = "";
  test: string | null = null;
  settings: Settings = { ...defaults };

  tracks: Track[] = [];
  recent: Track[] = [];
  hidden = new Set<string>();
  private hearts: Hearts = { songs: [], version: -1, aliases: null, pending: [] };
  private shelf: Shelf = { listener: "", lists: [], dirty: [], deleted: [] };

  tab: Tab = "library";
  place: Place = { kind: "songs" };
  expanded = false;
  sheet: Sheet | null = null;
  notice: Notice | null = null;
  busy: string | null = null;
  replaying = false;
  /** A narrow window has no room for the queue beside the music. There it slides over it, while `peek` is on. */
  narrow = false;
  peek = false;

  // ---- Home server
  home: Home | null = null;
  online = false;
  room: Room | null = null;
  roomBusy = false;
  route: Route = "automatic";
  private roomItems: Track[] = [];

  // ---- This computer
  private localQueue: Track[] = [];
  private index = 0;
  private here: Track | null = null;
  private wanted = false;
  private loading = false;
  private length = 0;
  failure: string | null = null;
  repeat: Repeat = "off";
  sleep: Sleep = "off";
  practice: [number, number] | null = null;
  private audio = new Audio();
  private quiet = new Audio();
  private token = 0;
  private spot = { position: 0, at: 0 };
  private deadline = 0;
  private sleeper = 0;
  private looper = 0;

  // ---- Lyrics
  words: Word[] | null = null;
  lines: Word[][] = [];
  untimed: string | null = null;
  finding = false;
  lyricFailure: string | null = null;
  shift = 0;
  private lyrics: Record<string, Lyrics> = {};
  private shifts: Record<string, number> = {};
  private lyricKey = "";
  private cueVersion = -1;

  // ---- Telling the screens

  private version = 0;
  private listeners = new Set<() => void>();
  subscribe = (listener: () => void) => { this.listeners.add(listener); return () => { this.listeners.delete(listener); }; };
  snapshot = () => this.version;
  emit() { this.version++; this.listeners.forEach((listener) => listener()); }
  private set(change: Partial<Musyca>) { Object.assign(this, change); this.emit(); }

  async start() {
    const { memory, home, platform, test } = await system.start();
    this.platform = platform;
    this.test = test;
    this.home = home;
    this.settings = { ...defaults, ...(memory.settings as Partial<Settings>) };
    this.tracks = (memory.tracks as Track[]) ?? [];
    this.recent = (memory.recent as Track[]) ?? [];
    this.hearts = { ...this.hearts, ...(memory.hearts as Hearts) };
    this.shelf = { ...this.shelf, ...(memory.shelf as Shelf) };
    this.shelf.listener ||= (crypto.randomUUID() + crypto.randomUUID()).replaceAll("-", "");
    this.hidden = new Set(memory.hidden as string[]);
    this.lyrics = (memory.lyrics as Record<string, Lyrics>) ?? {};
    this.shifts = (memory.shifts as Record<string, number>) ?? {};
    taste.recall(memory.taste);
    this.listen();
    const slim = matchMedia("(max-width: 879px)"), fit = () => this.set({ narrow: slim.matches, peek: false });
    slim.addEventListener("change", fit);
    this.narrow = slim.matches;
    this.ready = true;
    this.emit();
    if (home) this.follow();
  }

  change<K extends keyof Settings>(key: K, value: Settings[K]) {
    this.settings = { ...this.settings, [key]: value };
    void system.remember("settings", this.settings);
    this.emit();
  }

  show(notice: Omit<Notice, "id">) {
    const id = Date.now() + Math.random();
    this.set({ notice: { id, ...notice } });
    setTimeout(() => { if (this.notice?.id === id) this.set({ notice: null }); }, notice.run ? 4900 : 3100);
  }
  problem(title: string, error?: unknown) {
    this.show({ title, detail: error === undefined ? undefined : reason(error), icon: "alert" });
  }
  dismiss() { this.set({ notice: null }); }
  open(sheet: Sheet | null) { this.set({ sheet }); }
  go(tab: Tab, place: Place = { kind: "songs" }) {
    if (tab === "search" || tab === "discover") system.core({ do: "warm" });
    // Everything that lies over the pages steps aside. A tab that is already open goes to its top.
    const { place: old } = this, here = tab === this.tab && place.kind === old.kind && (place as { id?: string }).id === (old as { id?: string }).id && !this.expanded && !this.sheet && !this.peek;
    this.set({ tab, place, expanded: false, sheet: null, peek: false });
    if (here) document.querySelector(".page > .scroll")?.scrollTo({ top: 0, behavior: "smooth" });
  }
  /** The launch once more, over the open window. */
  replay(on = true) { this.set({ replaying: on, sheet: on ? null : this.sheet }); }
  expand(expanded: boolean) { if (!expanded || this.current) this.set({ expanded, peek: false }); }
  get queueShown() { return !!this.current && (this.narrow ? this.peek : this.settings.showQueue); }
  showQueue(on: boolean) { if (this.narrow) this.set({ peek: on }); else this.change("showQueue", on); }

  clearHistory() { this.recent = []; void system.remember("recent", []); this.emit(); }

  // ---- What is playing

  get useHome() { return this.online && this.route !== "here"; }
  private get followed(): Track | null {
    return this.useHome && this.room?.queue?.length ? this.roomItems[this.room.currentIndex] ?? null : null;
  }
  /** The home server is playing what this window shows. */
  get shared() { return !!this.followed; }
  get current() { return this.followed ?? this.here; }
  get queue() { return this.shared ? this.roomItems : this.localQueue; }
  get position() { return this.shared ? this.room!.currentIndex : this.index; }
  get playing() { return this.shared ? this.room!.playing : this.wanted; }
  get buffering() { return this.shared ? !!this.room!.loading : this.loading; }
  get duration() { return this.shared ? this.followed!.seconds : this.length || this.here?.seconds || 0; }
  get elapsed() {
    if (this.shared) return this.room!.position + (this.room!.playing && !this.room!.loading ? now() - this.room!.at : 0);
    if (!this.here) return 0;
    if (this.stream) return this.spot.position + (this.wanted && !this.loading ? Math.min(now() - this.spot.at, 1.5) : 0);
    return this.audio.currentTime;
  }
  private get stream() { return !!this.here?.video; }
  get volume() { return this.shared ? this.room!.gain : this.settings.volume; }
  get device() { return this.platform === "win32" ? "PC" : this.platform === "darwin" ? "Mac" : "computer"; }
  playable = (track: Track) => !!track.video || !!track.saved;

  async play(song: Track, list: Track[], open = true) {
    const items = this.resolved(list);
    try {
      if (this.useHome && (song.video ? !this.home!.localOnly : !!song.remote)) {
        const from = items.slice(Math.max(0, items.findIndex((it) => it.key === song.key)))
          .filter((it) => (it.video ? !this.home!.localOnly : it.remote)).slice(0, 100);
        this.stop();
        this.receive(await system.control("set", { tracks: from.map((it) => (it.video ? wire(it) : { remote: it.remote })) }));
        if (open) this.expand(true);
        return;
      }
      if (!this.playable(song)) await this.save(song);
      const queue = this.resolved(items).filter(this.playable);
      const index = queue.findIndex((it) => it.key === song.key);
      if (index < 0) return;
      this.localQueue = queue;
      this.index = index;
      this.load();
      if (open) this.expand(true);
    } catch (error) { this.problem("This song couldn’t play", error); }
  }

  /** Puts songs in the player without a sound, ready for a press of play. */
  prepare(list: Track[]) {
    this.localQueue = list;
    this.index = 0;
    this.here = list[0] ?? null;
    if (!this.here) return;
    this.length = this.here.seconds;
    this.audio.preload = "none";
    this.audio.src = files.song(this.here);
    this.announce();
    this.emit();
  }

  async jump(position: number) {
    if (!this.queue[position]) return;
    if (this.shared) return this.control("select", { index: position });
    this.index = position;
    this.load();
  }

  private load() {
    const song = this.localQueue[this.index];
    if (!song) return;
    this.loop(null);
    if (this.sleep === "song" && this.here?.key !== song.key) this.sleep = "off";
    if (this.stream && !song.video) system.core({ do: "stop", token: this.token });
    this.here = song;
    this.failure = null;
    this.length = song.seconds;
    this.spot = { position: 0, at: now() };
    this.wanted = true;
    clearTimeout(this.deadline);
    if (song.video) {
      this.audio.pause();
      this.loading = true;
      this.token++;
      const token = this.token;
      system.core({ do: "volume", level: this.settings.volume });
      system.core({ do: "load", token, id: song.video.id });
      this.deadline = window.setTimeout(() => {
        if (this.token === token && this.loading) this.fail("This song took too long to load.");
      }, 55_000);
      void this.quiet.play().catch(() => {});
    } else {
      this.quiet.pause();
      this.loading = false;
      this.audio.src = files.song(song);
      this.audio.volume = this.settings.volume;
      void this.audio.play().catch(() => {});
    }
    this.recent = [song, ...this.recent.filter((it) => it.key !== song.key)].slice(0, 30);
    void system.remember("recent", this.recent);
    this.announce();
    this.emit();
  }

  private fail(message: string) {
    this.wanted = false;
    this.loading = false;
    this.quiet.pause();
    system.core({ do: "stop", token: this.token });
    this.set({ failure: message });
    this.announce();
  }

  private hear(event: CoreEvent) {
    if (event.gone) {
      if (this.stream && (this.wanted || this.loading)) this.fail("Playback stopped. Press play to try again.");
      return;
    }
    if (!this.stream || event.token !== this.token) return;
    if (event.duration && event.duration > 0) this.length = event.duration / 1000;
    if (event.position != null && event.position >= 0) {
      // Small delivery jitter must not make the lyrics stutter; a seek jumps at once.
      const heard = event.position / 1000, drift = this.elapsed - heard;
      this.spot = { position: Math.abs(drift) < 0.2 && this.wanted && !this.loading ? heard + drift * 0.85 : heard, at: now() };
    }
    if (!event.state) return;
    const at = this.elapsed;
    if (event.state === "ready") {
      clearTimeout(this.deadline);
      this.loading = false;
      this.spot = { position: at, at: now() };
    } else if (event.state === "buffering") {
      this.spot = { position: at, at: now() };
      this.loading = true;
    } else if (event.state === "ended") {
      this.loading = false;
      this.ended();
      return;
    } else if (event.state === "error") {
      this.fail(event.message || `This song couldn’t play${event.code ? ` (${event.code})` : ""}. Press play to try again.`);
      return;
    } else return;
    this.announce();
    this.emit();
  }

  private ended() {
    if (this.here && this.length > 40) taste.learn(this.here, "finish");
    if (this.sleep === "song") this.sleep = "off";
    else if (this.practice) { this.seek(this.practice[0], true); this.resume(); return; } else if (this.repeat === "song") { this.load(); return; } else if (this.index + 1 < this.localQueue.length || this.repeat === "queue") { void this.next(); return; }
    this.wanted = false;
    this.quiet.pause();
    this.spot = { position: this.length, at: now() };
    this.announce();
    this.emit();
  }

  private resume() {
    if (!this.here) return;
    if (this.failure || (this.stream && this.length > 0 && this.elapsed >= this.length - 0.1)) { this.load(); return; }
    this.wanted = true;
    if (this.stream) {
      this.spot.at = now();
      system.core({ do: "play", token: this.token });
      void this.quiet.play().catch(() => {});
    } else {
      if (this.audio.ended) this.audio.currentTime = 0;
      void this.audio.play().catch(() => {});
    }
    this.announce();
    this.emit();
  }

  private pause() {
    this.spot = { position: this.elapsed, at: now() };
    this.wanted = false;
    if (this.stream) system.core({ do: "pause", token: this.token });
    this.audio.pause();
    this.quiet.pause();
    this.announce();
    this.emit();
  }

  toggle() {
    if (this.shared) return void this.control(this.playing ? "stop" : "start");
    if (!this.here) return void this.again();
    if (this.wanted) this.pause(); else this.resume();
  }

  /** What the play key starts when nothing has played yet: the last song, or the first in the library. */
  private get resumable(): Track | undefined {
    const last = this.recent[0], own = last && this.tracks.find((it) => it.key === last.key);
    return own ?? (last?.video ? last : this.tracks[0]);
  }
  private async again() {
    const song = this.resumable;
    if (song) await this.play(song, song.video ? this.recent.filter((it) => it.video) : this.tracks, false);
  }

  /** Stops here, for the home server to take over. */
  private stop() {
    if (!this.here) return;
    if (this.stream) system.core({ do: "stop", token: this.token });
    this.token++;
    clearTimeout(this.deadline);
    this.audio.pause();
    this.audio.removeAttribute("src");
    this.quiet.pause();
    this.setSleep("off");
    this.loop(null);
    this.here = null;
    this.localQueue = [];
    this.wanted = this.loading = false;
    this.failure = null;
  }

  next() {
    if (this.playing && !this.buffering && this.elapsed > 1 && this.elapsed < 25 && this.current) taste.learn(this.current, "skip");
    return this.step(1);
  }
  previous() {
    if (!this.shared && this.elapsed > 4) return this.seek(0);
    return this.step(-1);
  }
  private step(by: number) {
    if (this.shared) return this.control(by < 0 ? "previous" : "next");
    const count = this.localQueue.length;
    if (count) { this.index = (this.index + by + count) % count; this.load(); }
  }

  seek(seconds: number, looping = false) {
    const target = Math.max(0, Math.min(seconds, this.duration || seconds));
    if (!looping && this.practice) this.loop(null);
    if (this.shared) return void this.control("skip", { index: this.position, expected: this.position, offset: Math.floor(target) });
    this.spot = { position: target, at: now() };
    if (this.stream) system.core({ do: "seek", token: this.token, ms: Math.round(target * 1000) });
    else if (this.here) this.audio.currentTime = target;
    this.announce();
    this.emit();
  }

  private volumes = 0;
  setVolume(level: number, done: boolean) {
    if (this.shared) { if (done) void this.control("setGain", { gain: level }); return; }
    this.settings = { ...this.settings, volume: level };
    this.audio.volume = level;
    // One change a frame is plenty for the engine.
    cancelAnimationFrame(this.volumes);
    this.volumes = requestAnimationFrame(() => system.core({ do: "volume", level }));
    if (done) this.change("volume", level); else this.emit();
  }

  cycleRepeat() { this.set({ repeat: { off: "queue", queue: "song", song: "off" }[this.repeat] as Repeat }); }

  setSleep(mode: Sleep) {
    clearTimeout(this.sleeper);
    this.sleep = mode;
    if (mode === "song") this.loop(null);
    if (typeof mode === "number") {
      this.sleeper = window.setTimeout(() => { this.sleep = "off"; this.loop(null); if (this.wanted) this.pause(); }, Math.max(0, mode - Date.now()));
    }
    this.emit();
  }

  /** Repeats one stretch of the song, to learn a line. */
  loop(part: [number, number] | null) {
    clearInterval(this.looper);
    if (!part && !this.practice) return;
    this.practice = part;
    if (part) {
      if (this.sleep === "song") this.sleep = "off";
      this.seek(part[0], true);
      if (!this.wanted) this.resume();
      this.looper = window.setInterval(() => {
        if (this.wanted && !this.loading && this.elapsed >= part[1] - 0.015) this.seek(part[0], true);
      }, 30);
    }
    this.emit();
  }

  // ---- The queue

  move(from: number, to: number) {
    if (from <= this.position || to <= this.position || !this.queue[from] || !this.queue[to]) return;
    if (this.shared) return void this.control("move", { index: from, to });
    const queue = [...this.localQueue];
    queue.splice(to, 0, ...queue.splice(from, 1));
    this.localQueue = queue;
    this.emit();
  }
  remove(at: number) {
    if (at <= this.position) return;
    if (this.shared) return void this.control("remove", { index: at });
    this.localQueue = this.localQueue.filter((_, i) => i !== at);
    this.emit();
  }
  shuffleUpcoming() {
    if (this.shared) return void this.control("shuffle");
    this.localQueue = [...this.localQueue.slice(0, this.index + 1), ...shuffled(this.localQueue.slice(this.index + 1))];
    this.emit();
  }
  clearUpcoming() {
    if (this.shared) return void this.control("trim");
    this.localQueue = this.localQueue.slice(0, this.index + 1);
    this.emit();
  }
  enqueue(song: Track, next: boolean) {
    if (this.shared) return void this.addToRoom([song], next);
    if (!this.here) return void this.play(song, [song], false);
    const queue = this.localQueue.filter((it, i) => i <= this.index || it.key !== song.key);
    queue.splice(next ? this.index + 1 : queue.length, 0, song);
    this.localQueue = queue;
    this.show({ title: next ? "Playing next" : "Added to queue", detail: song.title, icon: "queue", cover: song });
  }

  // ---- Library

  resolved(list: Track[]) {
    const known = new Map(this.tracks.map((it) => [it.key, it]));
    return list.map((it) => known.get(it.key) ?? it);
  }
  private keepTracks() { void system.remember("tracks", this.tracks); this.emit(); }

  async import() {
    if (this.busy) return;
    this.set({ busy: "Importing" });
    try {
      const { songs, problems } = await system.import();
      const known = new Set(songs.map((song) => song.key));
      this.tracks = [...songs, ...this.tracks.filter((it) => !known.has(it.key))];
      this.keepTracks();
      if (problems.length) this.problem(problems.length === 1 ? "One file was not added" : `${problems.length} files were not added`, problems[0]);
    } catch (error) { this.problem("Couldn’t add music", error); }
    this.set({ busy: null });
  }

  private async save(song: Track) {
    if (song.saved || !song.remote) throw new Error("Connect to your home server to save this song first.");
    this.set({ busy: "Saving " + song.title });
    try {
      await system.homeSave(wire(song) as Track);
      this.tracks = this.tracks.map((it) => (it.key === song.key ? { ...it, saved: true } : it));
      this.keepTracks();
    } finally { this.set({ busy: null }); }
  }
  async saveHere(song: Track) { try { await this.save(song); } catch (error) { this.problem("Couldn’t save this song", error); } }

  forget(song: Track) {
    this.open({
      kind: "ask", title: `Remove “${song.title}” from this ${this.device}? Musyca’s copy goes to the bin. Your original file stays where it is.`,
      action: "Remove", run: async () => {
        try {
          await system.forgetSong(song.key, song.ext);
          this.tracks = this.tracks.flatMap((it) => (it.key !== song.key ? [it] : it.remote ? [{ ...it, saved: false }] : []));
          this.keepTracks();
        } catch (error) { this.problem("Couldn’t remove this song", error); }
      },
    });
  }

  // ---- Favourites

  get favourites() { return this.hearts.songs; }
  private identity = (song: Track) => this.hearts.aliases?.[song.key] ?? song.key;
  liked(song: Track) { const key = this.identity(song); return this.hearts.songs.some((it) => this.identity(it) === key); }
  private keepHearts() { void system.remember("hearts", this.hearts); this.emit(); }
  heart(song: Track) {
    const liked = !this.liked(song), key = this.identity(song), other = (it: Track) => this.identity(it) !== key;
    this.hearts.songs = liked ? [song, ...this.hearts.songs.filter(other)] : this.hearts.songs.filter(other);
    this.hearts.pending = [...this.hearts.pending.filter((edit) => other(edit.song)), { id: crypto.randomUUID().toUpperCase(), song, liked }];
    this.hearts = { ...this.hearts };
    if (liked) taste.learn(song, "like");
    this.keepHearts();
    void this.flushHearts();
  }
  private accept(state: { heartVersion: number; hearts: Track[]; heartAliases?: Record<string, string> }, sent: string[] = []) {
    const next = { ...this.hearts, pending: this.hearts.pending.filter((edit) => !sent.includes(edit.id)) };
    if (state.heartVersion >= next.version) Object.assign(next, { version: state.heartVersion, songs: state.hearts, aliases: state.heartAliases ?? next.aliases ?? {} });
    this.hearts = next;
    for (const edit of next.pending) {
      next.songs = next.songs.filter((it) => this.identity(it) !== this.identity(edit.song));
      if (edit.liked) next.songs = [edit.song, ...next.songs];
    }
    this.keepHearts();
  }
  private flushing = false;
  private async flushHearts() {
    if (this.flushing || !this.online) return;
    this.flushing = true;
    try {
      while (this.hearts.version < 0 || this.hearts.pending.length) {
        const changes = this.hearts.pending, first = this.hearts.version < 0;
        this.accept(await system.homeHearts({
          imports: first ? this.hearts.songs.map(wire) : [], changes: changes.map((edit) => ({ ...edit, song: wire(edit.song) })),
        }), changes.map((edit) => edit.id));
      }
    } catch { /* they wait for the next connection */ }
    this.flushing = false;
  }

  hide(song: Track) { taste.learn(song, "hide"); this.hidden = new Set([...this.hidden, song.key]); this.keepHidden(); }
  unhide() { this.hidden = new Set(); this.keepHidden(); }
  private keepHidden() { void system.remember("hidden", [...this.hidden]); this.emit(); }

  // ---- Playlists

  get playlists() { return this.shelf.lists; }
  playlist(id: string) { return this.shelf.lists.find((list) => list.id === id); }
  private keepShelf() { void system.remember("shelf", this.shelf); this.emit(); void this.syncPlaylists(); }
  savePlaylist(list: Playlist): boolean {
    const name = list.name.trim();
    if (!name || name.length > 80) { this.problem("Use a name between 1 and 80 characters."); return false; }
    if (list.tracks.length > 1000) { this.problem("A playlist holds up to 1,000 songs."); return false; }
    const next = { ...list, name }, known = this.playlist(list.id);
    if (!known && this.shelf.lists.length >= 200) { this.problem("Musyca keeps up to 200 playlists."); return false; }
    this.shelf = {
      ...this.shelf, lists: known ? this.shelf.lists.map((it) => (it.id === list.id ? next : it)) : [next, ...this.shelf.lists],
      dirty: [...new Set([...this.shelf.dirty, list.id])], deleted: this.shelf.deleted.filter((id) => id !== list.id),
    };
    this.keepShelf();
    return true;
  }
  deletePlaylist(id: string) {
    this.shelf = {
      ...this.shelf, lists: this.shelf.lists.filter((it) => it.id !== id),
      dirty: this.shelf.dirty.filter((it) => it !== id), deleted: [...this.shelf.deleted, id],
    };
    if (this.place.kind === "playlist" && this.place.id === id) this.place = { kind: "songs" };
    this.keepShelf();
  }
  private syncing = false;
  private async syncPlaylists() {
    if (this.syncing || !this.online) return;
    this.syncing = true;
    try {
      const before = this.shelf;
      const lists = await system.homePlaylists(before.listener, {
        changes: before.lists.filter((it) => before.dirty.includes(it.id)).map((it) => ({ ...it, tracks: it.tracks.map(wire) })), deleted: before.deleted,
      });
      if (this.shelf === before) {
        this.shelf = { ...before, lists, dirty: [], deleted: [] };
        void system.remember("shelf", this.shelf);
        this.emit();
      } else setTimeout(() => void this.syncPlaylists(), 300);
    } catch { /* they wait for the next connection */ }
    this.syncing = false;
  }

  // ---- Home server

  private following = 0;
  private async follow() {
    const run = ++this.following;
    let songs = 0;
    while (this.home && run === this.following) {
      try {
        const room = await system.control(this.online ? "follow" : "status", this.online
          ? { sequence: this.room?.sequence ?? -1, playing: this.room?.playing ?? false, heartVersion: this.hearts.aliases ? this.hearts.version : -1 } : {});
        if (run !== this.following) return;
        const first = !this.online;
        this.online = true;
        this.receive(room);
        if (first || now() - songs > 60) { songs = now(); void this.refresh(); }
      } catch {
        if (run !== this.following) return;
        if (this.online) { this.online = false; this.room = null; this.roomItems = []; this.emit(); this.readLyrics(); }
        await new Promise((done) => setTimeout(done, 4000));
      }
    }
  }
  private async refresh() {
    try {
      const list = await system.homeSongs(), local = new Map(this.tracks.map((it) => [it.key, it]));
      const remote = new Set(list.map((it) => it.key));
      this.tracks = [
        ...list.map((it) => ({ ...it, saved: local.get(it.key)?.saved, cover: local.get(it.key)?.cover })),
        ...this.tracks.filter((it) => !remote.has(it.key) && it.saved).map((it) => ({ ...it, remote: null })),
      ];
      this.keepTracks();
    } catch { /* the queue still works */ }
    void this.flushHearts();
    void this.syncPlaylists();
  }

  private receive(value: Omit<Room, "at"> & { heartVersion?: number; heartAliases?: Record<string, string> }) {
    const old = this.room;
    if (old && (value.sequence ?? 0) < (old.sequence ?? 0)) return;
    if (value.heartVersion !== undefined && value.hearts && this.hearts.version >= 0 && value.heartVersion > this.hearts.version)
      this.accept({ heartVersion: value.heartVersion, hearts: value.hearts, heartAliases: value.heartAliases });
    this.room = { ...value, queue: value.queue ?? old?.queue, tracks: value.tracks ?? old?.tracks, at: now() };
    const remotes = new Map(this.tracks.filter((it) => it.remote).map((it) => [it.remote!, it]));
    this.roomItems = this.room.tracks ? this.resolved(this.room.tracks) : (this.room.queue ?? []).map((id) => remotes.get(id)
      ?? { key: "nd-" + id, remote: id, title: "Library updating…", artist: this.home?.name ?? "", ext: "mp3", seconds: 0 });
    if (old && this.settings.sharedNotices && !this.roomBusy && value.tracks && old.tracks && value.tracks.length > old.tracks.length)
      this.show({ title: "Added to shared queue", detail: value.tracks.at(-1)!.title, cover: value.tracks.at(-1) });
    if (this.shared && this.here) this.stop();
    this.announce();
    this.emit();
    if (this.shared && (value.cueVersion ?? 0) > this.cueVersion) void this.readCues(value.cueVersion ?? 0);
  }

  async control(action: string, params: Record<string, unknown> = {}) {
    if (this.roomBusy) return;
    this.set({ roomBusy: true });
    try {
      this.receive(await system.control(action, { expected: this.room?.currentIndex, revision: this.room?.revision ?? "", ...params }));
    } catch (error) { this.problem("The home server did not do that", error); }
    this.set({ roomBusy: false });
  }
  async addToRoom(songs: Track[], next = false) {
    const items = this.resolved(songs).filter((it) => it.video || it.remote);
    if (!items.length) return this.problem("This song is not on your home server.");
    await this.control(next ? "insert" : "add", { tracks: items.map((it) => (it.video ? wire(it) : { remote: it.remote })) });
    this.show({ title: next ? "Playing next at home" : "Added at home", detail: items[0].title, cover: items[0] });
  }
  select(route: Route) {
    this.route = route;
    if (this.shared && this.here) this.stop();
    this.announce();
    this.emit();
  }
  async pair(code: string) {
    await system.pair(code);
    this.home = (await system.start()).home;
    this.online = false;
    void this.follow();
    this.show({ title: "Connected", detail: this.home?.name, icon: "check" });
  }
  async unpair() {
    await system.forgetHome();
    this.following++;
    this.tracks = this.tracks.filter((it) => it.saved).map((it) => ({ ...it, remote: null }));
    this.hearts = { ...this.hearts, version: -1, aliases: null };
    this.set({ home: null, online: false, room: null });
    this.roomItems = [];
    this.keepTracks();
    this.keepHearts();
  }

  // ---- Lyrics

  private useWords(words: Word[] | null) { this.words = words; this.lines = lay(words ?? [], this.shared); }

  private readLyrics() {
    const song = this.current, key = song ? (this.shared ? "home:" : "") + song.key : "";
    if (key === this.lyricKey) return;
    this.lyricKey = key;
    this.cueVersion = -1;
    this.untimed = this.lyricFailure = null;
    this.finding = false;
    this.shift = song ? this.shifts[song.key] ?? 0 : 0;
    const known = song && this.lyrics[song.key];
    this.untimed = known?.plain ?? null;
    this.useWords(known?.words ?? (known?.lrc ? parse(known.lrc, known.duration ?? song!.seconds) : null));
    this.emit();
    if (song && !known) void this.find(song, key);
  }
  private async find(song: Track, key: string) {
    if (!this.settings.lyricsOnline) return this.set({ lyricFailure: "Looking for lyrics online is off in Settings." });
    this.set({ finding: true });
    try {
      const found = await system.lyrics({ title: song.title, artist: song.artist, seconds: song.seconds });
      if (found) this.keepLyrics(song, found);
      if (this.lyricKey === key && !this.words) {
        if (found) this.useWords(parse(found.lrc, found.duration || song.seconds));
        else this.lyricFailure = "No timed lyrics found for this song.";
      }
    } catch (error) { if (this.lyricKey === key) this.lyricFailure = reason(error); }
    if (this.lyricKey === key) this.set({ finding: false });
  }
  private async readCues(version: number) {
    const song = this.followed;
    if (!song) return;
    this.cueVersion = version;
    try {
      const map = await system.homeCues(song.key);
      if (this.followed?.key !== song.key || !map) return;
      if (map.kind === "instrumental" || map.plain) { this.untimed = map.kind === "instrumental" ? "Instrumental" : map.plain!; this.useWords(null); } else if (map.words?.length) this.useWords(map.words);
      this.emit();
    } catch { /* what was found before stays */ }
  }
  private keepLyrics(song: Track, lyrics: Lyrics) {
    const entries = Object.entries({ ...this.lyrics, [song.key]: lyrics });
    this.lyrics = Object.fromEntries(entries.slice(-600));
    void system.remember("lyrics", this.lyrics);
  }
  async importLyrics() {
    const song = this.current;
    if (!song) return;
    try {
      const lrc = await system.lyricsFile();
      if (lrc === null) return;
      const words = parse(lrc, this.duration);
      if (!words.length) return this.problem("This file has no timed lyrics.");
      this.keepLyrics(song, { lrc, duration: this.duration });
      this.untimed = null;
      this.useWords(words);
      this.emit();
    } catch (error) { this.problem("Couldn’t read the lyrics", error); }
  }
  setShift(shift: number) {
    if (!this.current) return;
    this.shift = Math.max(-30, Math.min(30, Math.round(shift * 10) / 10));
    this.shifts = { ...this.shifts, [this.current.key]: this.shift };
    void system.remember("shifts", this.shifts);
    this.emit();
  }
  loopLine(line: Word[]) {
    const start = Math.max(0, line[0].start - this.shift - 0.18), end = Math.min(this.duration, line.at(-1)!.end - this.shift + 0.28);
    if (end > start + 0.3) this.loop([start, end]);
  }
  loopCurrent() {
    if (this.practice) return this.loop(null);
    const at = this.elapsed + this.shift, line = this.lines.findLast((it) => it[0].start <= at) ?? this.lines[0];
    if (line) this.loopLine(line);
  }

  // ---- The system's own controls

  private listen() {
    this.quiet.src = silence();
    this.quiet.loop = true;
    system.onCore((event) => this.hear(event));
    system.onCommand((action) => { if (action === "toggle") this.toggle(); else if (action === "next") void this.next(); else void this.previous(); });
    system.onImporting((done, all) => this.set({ busy: `Importing ${Math.min(done + 1, all)} of ${all}` }));
    this.audio.addEventListener("ended", () => { if (!this.stream) this.ended(); });
    this.audio.addEventListener("durationchange", () => { if (Number.isFinite(this.audio.duration)) { this.length = this.audio.duration; this.announce(); this.emit(); } });
    this.audio.addEventListener("error", () => { if (this.here && !this.stream && this.audio.hasAttribute("src")) this.fail("This file could not be played."); });
    const session = navigator.mediaSession;
    session.setActionHandler("play", () => { if (!this.playing) this.toggle(); });
    session.setActionHandler("pause", () => { if (this.playing) this.toggle(); });
    session.setActionHandler("nexttrack", () => void this.next());
    session.setActionHandler("previoustrack", () => void this.previous());
    session.setActionHandler("seekto", (event) => this.seek(event.seekTime ?? 0));
  }
  private announced = "";
  private announce() {
    const song = this.current, session = navigator.mediaSession;
    if (this.announced !== (song?.key ?? "")) {
      this.announced = song?.key ?? "";
      const cover = song && artwork(song, true);
      session.metadata = song ? new MediaMetadata({ title: song.title, artist: song.artist, artwork: cover ? [{ src: cover, sizes: "544x544" }] : [] }) : null;
      if (!song) this.expanded = false;
      this.readLyrics();
    }
    session.playbackState = song ? (this.playing ? "playing" : "paused") : "none";
    // Music at home makes no sound here, and the media keys follow what does.
    if (this.shared) { if (this.playing) void this.quiet.play().catch(() => {}); else this.quiet.pause(); }
    if (this.duration > 0) session.setPositionState({ duration: this.duration, position: Math.min(this.elapsed, this.duration), playbackRate: 1 });
    system.playing(this.playing && !this.shared, song?.title);
  }

  playOnline(video: Video, results: Video[]) { return this.play(online(video), results.map(online)); }
}

export const app = new Musyca();
export function useApp() { useSyncExternalStore(app.subscribe, app.snapshot); return app; }
