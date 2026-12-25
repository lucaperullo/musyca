import { useSyncExternalStore } from "react";
import { taste } from "./discover";
import { dislikes } from "./dislikes";
import { lines as lay, parse } from "./lyrics";
import { goesHome, standIn, standInQuery } from "./output";
import { fondness, makeMixes, type Known, type Mix, type Play } from "./mixes";
import {
  artwork, files, online, reason, shuffled, system,
  type CoreEvent, type Home, type NearHome, type Playlist, type Room, type Track, type TV, type TVEvent, type Updates, type Video, type Word, type House, type Housemate,
} from "./model";

/** Everything Musyca is doing, in one place. Screens read it through `useApp` and call its methods.
 * The rules are the phone apps': one queue, played here or by the home server it is paired with. */

export type Tab = "library" | "discover" | "favourites" | "search";
export type Route = "automatic" | "home" | "here";
export type Repeat = "off" | "queue" | "song";
export type Sleep = "off" | "song" | number;
export type Notice = { id: number; title: string; detail?: string; icon?: string; cover?: Track; action?: string; run?: () => void; stay?: number };
export type Sheet =
  | { kind: "settings"; at?: string } | { kind: "new"; songs: Track[] } | { kind: "choose"; song: Track } | { kind: "edit"; id: string }
  | { kind: "add"; id: string } | { kind: "queue" } | { kind: "finder" } | { kind: "timer" }
  /** A home asks for its code. `fault` is what was wrong with the last one. */
  | { kind: "code"; home: NearHome; fault?: string; back?: Sheet }
  /** `back` is the sheet the question came from. */
  | { kind: "ask"; title: string; action: string; run: () => void; back?: Sheet };
/** Where the library is: its front, all playlists, one of them, one that was made for you, or one of someone else at home. */
export type Place = { kind: "songs" } | { kind: "playlists" } | { kind: "playlist" | "mix" | "shared"; id: string };

type HeartEdit = { id: string; song: Track; liked: boolean };
type Hearts = { songs: Track[]; version: number; aliases: Record<string, string> | null; pending: HeartEdit[] };
type Shelf = { listener: string; lists: Playlist[]; dirty: string[]; deleted: string[] };
type Lyrics = { lrc?: string; duration?: number; words?: Word[]; plain?: string };

const defaults = {
  /** The others at home see this computer's playlists. */
  sharePlaylists: true,
  launchSound: true, showQueue: true, continuous: true, newArtists: false, sharedNotices: true, offlineNotices: true,
  volume: 1, openedBefore: false,
  /** Search also finds shows and episodes. */
  podcasts: false,
  /** How the panes look. Solid ones cost the graphics chip nothing. */
  glass: "clear" as "clear" | "frosted" | "solid",
  /** Looks for a newer Musyca once a day. */
  updates: true,
  colours: true, lyricsSize: "medium" as "small" | "medium" | "large", lyricsOnline: true,
};
export type Settings = typeof defaults;

const now = () => performance.now() / 1000;
/** What a home server may be told about a song: only what the phone apps send. */
const wire = ({ key, remote, title, artist, ext, seconds, video }: Track) => ({ key, remote: remote ?? undefined, title, artist, ext, seconds, video: video ?? undefined });

/** What to say about a song YouTube won't play, and whether the next one may well work. */
function trouble(song: Track, code?: string | null, message?: string | null): { title: string; detail: string; passing: boolean; hiccup?: boolean } {
  const title = `Can’t play “${song.title}”`, said = message?.split("\n")[0].trim();
  if (/confirm your age/i.test(message ?? "")) return { title, detail: "YouTube only plays it after signing in.", passing: true };
  if (/\bbot\b/i.test(message ?? "")) return { title: "YouTube wants a sign-in", detail: "It doesn’t trust this connection right now. Try again later.", passing: false };
  if (["LOGIN_REQUIRED", "UNPLAYABLE", "ERROR"].includes(code ?? "")) return { title, detail: said || "YouTube doesn’t offer it here.", passing: true };
  return { title, detail: said || "Check your connection, then press play.", passing: false, hiccup: true };
}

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
  /** What the others at home listen to */
  house: House = { version: "" };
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
  /** This computer was chosen as the output by somebody, and when music was last heard on it */
  private byHand = false;
  private heard = 0;
  /** The newest pick. An older one that still waits gives up. */
  private turn = 0;
  private sending: Promise<unknown> = Promise.resolve();
  /** The songs this computer last sent to the home. Anything else that plays there is someone else's. */
  private sent = new Set<string>();
  private roomItems: Track[] = [];
  /** Homes in this network that this computer hasn't joined. */
  homes: NearHome[] = [];
  /** The home that is being joined, or that a song is being fetched from. */
  joining: string | null = null;
  fetching = false;
  private sighted = new Map<string, { home: NearHome; at: number }>();
  private offers: Record<string, number> = {};
  private opened = false;
  private offered = false;

  // ---- This computer
  private localQueue: Track[] = [];
  private index = 0;
  private here: Track | null = null;
  private wanted = false;
  private loading = false;
  private length = 0;
  failure: string | null = null;
  /** YouTube makes this song wait, long enough to say so. */
  waiting = false;
  repeat: Repeat = "off";
  sleep: Sleep = "off";
  practice: [number, number] | null = null;
  /** A song in a file plays through the engine too, which can take its singer out. What the engine can't
   * read plays in the page, with the singer as loud as ever. */
  private byCore = false;
  private plain = new Set<string>();
  /** The singer's volume: whether it is turned down, and to what */
  singer = { on: false, level: 0 };
  /** Looking for the voice in the song */
  seeking = false;
  /** Karaoke across the whole window */
  karaoke = false;
  private audio = new Audio();
  private quiet = new Audio();
  private token = 0;
  private spot = { position: 0, at: 0 };
  private deadline = 0;
  private sleeper = 0;
  private waiter = 0;
  /** Songs YouTube refused one after another. */
  private refused = 0;
  /** The song that already got its second try. */
  private retried = "";
  /** The song that someone picked. It isn't passed over when YouTube refuses it. */
  private chosen = "";
  /** What the engine was last asked to prepare. */
  private asked = { from: "", id: "", at: 0 };
  /** Where an episode goes on once it plays. */
  private resumeAt = 0;
  private episodes: Record<string, number> = {};
  private noted = 0;
  /** Finds more songs when the queue runs out. */
  private source: (() => Promise<Track[]>) | null = null;
  private refilling = false;
  private looper = 0;

  // ---- A TV
  /** The TV that plays instead of this computer. */
  tv: TV | null = null;
  tvs: TV[] = [];
  linked: TV[] = [];
  looking = false;
  /** The TV that is being connected. */
  reaching: string | null = null;
  advert = false;
  private tvVolume = 1;
  private tvList: string[] = [];
  /** The video the TV was told to play, until it says so itself. */
  private tvWant: string | null = null;
  private tvFrom: number | null = null;
  private tvEnd = 0;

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
  emit() {
    if (this.karaoke && !this.current) { this.karaoke = false; this.singer = this.before; }
    this.followSinger();
    this.version++;
    this.listeners.forEach((listener) => listener());
  }
  private set(change: Partial<Musyca>) { Object.assign(this, change); this.emit(); }

  async start() {
    const { memory, updates, home, platform, test } = await system.start();
    this.platform = platform;
    this.test = test;
    this.home = home;
    this.settings = { ...defaults, ...(memory.settings as Partial<Settings>) };
    this.tracks = (memory.tracks as Track[]) ?? [];
    this.recent = (memory.recent as Track[]) ?? [];
    this.hearts = { ...this.hearts, ...(memory.hearts as Hearts) };
    this.shelf = { ...this.shelf, ...(memory.shelf as Shelf) };
    this.shelf.listener ||= (crypto.randomUUID() + crypto.randomUUID()).replaceAll("-", "");
    this.house = (memory.household as House) ?? this.house;
    this.hidden = new Set(memory.hidden as string[]);
    this.lyrics = (memory.lyrics as Record<string, Lyrics>) ?? {};
    this.shifts = (memory.shifts as Record<string, number>) ?? {};
    this.episodes = (memory.episodes as Record<string, number>) ?? {};
    this.linked = (memory.tvs as TV[]) ?? [];
    taste.recall(memory.taste);
    dislikes.recall(memory.dislikes);
    this.plays = (memory.plays as Play[]) ?? this.recent.filter((it) => !it.video?.podcast).map((song, i) => ({ key: song.key, at: Math.floor(Date.now() / 1000) - i * 3600, done: true, song }));
    const made = memory.mixes as { day: string; list: Mix[] } | undefined;
    this.mixDay = made?.day ?? "";
    this.mixes = made?.list ?? [];
    setTimeout(() => void this.mixAgain(), 20_000);
    setInterval(() => { if (!document.hidden) void this.mixAgain(); }, 1_800_000);
    setInterval(() => { if (this.here && this.wanted && !this.loading && !this.tv) this.heard = Date.now(); }, 10_000);
    this.listen();
    const slim = matchMedia("(max-width: 879px)"), fit = () => this.set({ narrow: slim.matches, peek: false });
    slim.addEventListener("change", fit);
    this.narrow = slim.matches;
    this.ready = true;
    this.emit();
    if (home) this.follow();
    this.offers = (memory.homeOffers as Record<string, number>) ?? {};
    const look = () => { if (!document.hidden) void this.lookForHomes(); };
    look();
    setInterval(() => { if (!this.home || !this.online) look(); }, 8_000);
    if (updates) {
      this.updates = updates;
      this.updateLooked = (memory.updateLooked as number) ?? 0;
      this.updateTold = (memory.updateTold as string) ?? "";
      system.onUpdate((updatePart) => this.set({ updatePart }));
      setTimeout(() => void this.lookForUpdate(), 9_000);
      setInterval(() => void this.lookForUpdate(), 3_600_000);
    }
    addEventListener("online", look);
    document.addEventListener("visibilitychange", look);
  }
  /** The launch is over and the window can be used. */
  settle() {
    this.opened = true;
    this.offerHome();
    // The player takes seconds to get ready. This way the first song needn't wait for it.
    setTimeout(() => system.core({ do: "warm" }), 1_000);
  }

  change<K extends keyof Settings>(key: K, value: Settings[K]) {
    this.settings = { ...this.settings, [key]: value };
    void system.remember("settings", this.settings);
    this.emit();
    if (key === "sharePlaylists") void this.syncPlaylists();
  }

  show(notice: Omit<Notice, "id">) {
    const id = Date.now() + Math.random();
    this.set({ notice: { id, ...notice } });
    setTimeout(() => { if (this.notice?.id === id) this.set({ notice: null }); }, notice.stay ?? (notice.run || notice.icon === "alert" ? 4900 : 3100));
  }
  problem(title: string, error?: unknown) {
    this.show({ title, detail: error === undefined ? undefined : reason(error), icon: "alert" });
  }
  dismiss() { this.set({ notice: null }); }
  open(sheet: Sheet | null) { this.set({ sheet }); }
  go(tab: Tab, place: Place = { kind: "songs" }) {
    if (tab === "search" || tab === "discover") system.core({ do: "warm" });
    if (tab === "library") void this.mixAgain();
    // Everything that lies over the pages steps aside. A tab that is already open goes to its top.
    const { place: old } = this, here = tab === this.tab && place.kind === old.kind && (place as { id?: string }).id === (old as { id?: string }).id && !this.expanded && !this.sheet && !this.peek;
    this.setKaraoke(false);
    this.set({ tab, place, expanded: false, sheet: null, peek: false });
    if (here) document.querySelector(".page > .scroll")?.scrollTo({ top: 0, behavior: "smooth" });
  }
  /** The launch once more, over the open window. */
  replay(on = true) { this.set({ replaying: on, sheet: on ? null : this.sheet }); }
  expand(expanded: boolean) { if (!expanded || this.current) this.set({ expanded, peek: false }); }
  get queueShown() { return !!this.current && (this.narrow ? this.peek : this.settings.showQueue); }
  showQueue(on: boolean) { if (this.narrow) this.set({ peek: on }); else this.change("showQueue", on); }

  clearHistory() {
    this.recent = [];
    this.plays = [];
    this.mixDay = "";
    this.mixes = [];
    for (const [key, value] of [["recent", []], ["plays", []], ["mixes", { day: "", list: [] }]] as const) void system.remember(key, value);
    this.emit();
    void this.mixAgain();
  }

  // ---- A newer Musyca

  updates: Updates | null = null;
  updating: "" | "looking" | "fetching" | "ready" | "installing" = "";
  updatePart = 0;
  /** The last look came to nothing. */
  updateLost = false;
  updateLooked = 0;
  private updateTold = "";
  /** Once a day by itself, or at once when you ask. */
  async lookForUpdate(asked = false) {
    const since = Date.now() - this.updateLooked;
    if (!this.updates || this.updating || (!asked && (!this.settings.updates || (since >= 0 && since < 86_400_000)))) return;
    this.set({ updating: "looking", updateLost: false });
    try {
      const found = await system.updateLook();
      this.updates = { ...this.updates, found };
      void system.remember("updateLooked", this.updateLooked = Date.now());
      // Said once for each version. It stays in Settings, About.
      if (found && !asked && found.version !== this.updateTold) {
        void system.remember("updateTold", this.updateTold = found.version);
        this.show({ title: `Musyca ${found.version} is here`, detail: "A new version", icon: "download", action: "Update", stay: 9000, run: () => { this.open({ kind: "settings", at: "about" }); void this.fetchUpdate(); } });
      }
    } catch { this.updateLost = true; }
    this.set({ updating: "" });
  }
  async fetchUpdate() {
    if (!this.updates?.found || this.updating) return;
    if (this.updates.kind === "page") return system.updatePage();
    this.set({ updating: "fetching", updatePart: 0 });
    try {
      await system.updateFetch();
      this.set({ updating: "ready" });
      if (this.sheet?.kind !== "settings") this.show({ title: `Musyca ${this.updates.found.version} is ready`, detail: "Musyca closes and opens again", icon: "download", action: "Restart", stay: 12_000, run: () => void this.installUpdate() });
    } catch (error) {
      this.set({ updating: "" });
      this.problem("Couldn’t update", error);
    }
  }
  /** Closes Musyca and opens the new one. */
  async installUpdate() {
    if (this.updating !== "ready") return;
    this.set({ updating: "installing" });
    try { if (!await system.updateInstall()) this.set({ updating: "ready" }); } catch (error) {
      this.set({ updating: "" });
      this.problem("Couldn’t update", error);
    }
  }

  // ---- What was played, and the playlists made from it

  plays: Play[] = [];
  mixes: Mix[] = [];
  /** The mix that is being made again, or "all". */
  mixing: string | null = null;
  private mixDay = "";
  private began = 0;
  private counted = false;
  /** Counts a song once it was really heard. */
  private notePlay(done = false) {
    const song = this.here, at = this.elapsed;
    if (!song || this.counted || song.video?.podcast || (this.loading && !done)) return;
    const heard = at - this.began;
    if (!done && heard < 30 && !(this.length > 0 && heard >= this.length / 2)) return;
    this.counted = true;
    const mine = this.tracks.some((it) => it.key === song.key);
    // The song itself is kept once, with its last play.
    this.plays = [{ key: song.key, at: Math.floor(Date.now() / 1000), done: done || (this.length > 0 && at >= this.length * 0.85), ...(!mine && { song }) },
      ...this.plays.map((it) => (it.key === song.key && it.song ? { key: it.key, at: it.at, done: it.done } : it))].slice(0, 2000);
    void system.remember("plays", this.plays);
  }
  get known(): Known {
    const { tracks, plays, shelf: { lists: playlists }, hearts: { songs: favourites } } = this, hidden = new Set(this.hidden);
    for (const song of [...tracks, ...playlists.flatMap((list) => list.tracks), ...plays.flatMap((it) => it.song ?? [])]) if (this.unwelcome(song)) hidden.add(song.key);
    return { tracks, favourites, playlists, plays, hidden };
  }
  readonly catalogue = { radio: system.neighbours, find: system.search };
  /** A mix without what you disliked since it was made. */
  welcome = (mix: Mix): Mix => ({ ...mix, tracks: mix.tracks.filter((it) => !this.unwelcome(it)) });
  get made() { return this.mixes.map(this.welcome).filter((mix) => mix.tracks.length); }
  mix(id: string) { return this.made.find((it) => it.id === id); }
  /** Once a day, or one of them because you asked for it. */
  async mixAgain(only?: Mix) {
    const day = new Date().toDateString();
    if (this.mixing || (!only && this.mixDay === day)) return;
    this.set({ mixing: only?.id ?? "all" });
    this.weigh();
    const { mixes, reached } = await makeMixes(this.known, this.catalogue, only).catch(() => ({ mixes: [] as Mix[], reached: false }));
    this.mixing = null;
    if (only) {
      if (mixes[0]) this.mixes = this.mixes.map((it) => (it.id === only.id ? mixes[0] : it));
      else this.problem("No other songs right now", "Try again a little later.");
    } else if (mixes.length && (reached || !this.mixes.length)) {
      this.mixes = mixes;
      // Without the catalogue only a part of them could be made.
      if (reached) this.mixDay = day;
    }
    void system.remember("mixes", { day: this.mixDay, list: this.mixes });
    this.emit();
  }
  keepMix(mix: Mix) {
    const id = crypto.randomUUID().toUpperCase();
    if (this.savePlaylist({ id, name: mix.name, detail: mix.why, tracks: mix.tracks, picks: [] }))
      this.show({ title: "Kept as a playlist", detail: mix.name, icon: "check", action: "Open", run: () => this.go("library", { kind: "playlist", id }) });
  }
  addTo(id: string, songs: Track[]) {
    const list = this.playlist(id), keys = new Set(list?.tracks.map((it) => it.key)), fresh = songs.filter((it) => !keys.has(it.key));
    if (!list) return;
    if (!fresh.length) return this.show({ title: `Already in ${list.name}`, cover: songs[0] });
    if (this.savePlaylist({ ...list, tracks: [...list.tracks, ...fresh] })) this.show({ title: `Added to ${list.name}`, detail: fresh.length > 1 ? `${fresh.length} songs` : fresh[0].title, cover: fresh[0] });
  }

  // ---- What is playing

  get useHome() { return this.online && this.route !== "here" && !this.tv; }
  get followed(): Track | null {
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
    if (this.left !== null) return this.left;
    // The engine reports all the time, a TV only when something changes.
    if (this.stream) return this.spot.position + (this.wanted && !this.loading ? Math.min(now() - this.spot.at, this.tv ? Infinity : 1.5) : 0);
    return this.audio.currentTime;
  }
  /** The engine plays it, or a TV. */
  private get stream() { return !!this.here?.video || this.byCore; }
  get volume() { return this.shared ? this.room!.gain : this.tv ? this.tvVolume : this.settings.volume; }
  /** The line under the title: who it is by, or what it waits for. */
  get byline() { return this.shared || !this.current ? this.current?.artist : this.advert ? "Advert on the TV" : this.waiting ? "Waiting for YouTube…" : this.current.artist; }
  /** Whether the home plays, or would play the next song. A song that is only here plays here. */
  get atHome() { return this.shared || (this.useHome && !this.here); }
  get device() { return this.platform === "win32" ? "PC" : this.platform === "darwin" ? "Mac" : "computer"; }
  /** What only the home has is fetched when its turn comes. */
  playable = (track: Track) => !!track.video || !!track.saved || (!!track.remote && this.online);

  /** Music that somebody picks. Every list and every single song starts here.
   * `source` finds what comes after the list. `alone`: the list only surrounds the song, as search results do. */
  async play(song: Track, list: Track[], open = true, source: (() => Promise<Track[]>) | null = null, alone = false) {
    const items = this.resolved(list), turn = ++this.turn, here = this.route === "here";
    if (this.tv && !song.video) return this.problem("Your own files play only here");
    this.source = source;
    try {
      if (!this.tv && goesHome({ here, online: this.online, homePlays: !!this.room?.playing, playsHere: !!this.here && this.wanted, byHand: this.byHand, silent: (Date.now() - this.heard) / 1000 })) {
        const there = await this.forHome(song, items);
        if (turn !== this.turn) return;
        const went = there.length > 0 && await this.send(there, alone && !!this.room?.playing, turn);
        if (turn !== this.turn) return;
        if (went) { if (open) this.expand(true); return; }
      }
      if (!this.playable(song)) await this.save(song);
      const queue = this.resolved(items).filter((it) => (this.tv ? !!it.video : this.playable(it)));
      const index = queue.findIndex((it) => it.key === song.key);
      if (index < 0) return;
      // Only this device has the song, and the home has a queue of its own.
      if (this.shared) this.stay();
      this.localQueue = queue;
      this.index = index;
      this.chosen = queue[index].key;
      this.load();
      if (open) this.expand(true);
    } catch (error) { this.problem("This song couldn’t play", error); }
  }

  // ---- Picked music on its way to the home

  private fits = (it: Track) => (it.video ? !this.home!.localOnly : !!it.remote);
  /** What the home gets of a list: from the picked song on, without what only this computer has. If that is the
   * picked song itself, its online version goes there. Nothing when there is none. */
  private async forHome(song: Track, items: Track[]): Promise<Track[]> {
    let [first] = this.resolved([song]);
    if (!this.fits(first)) {
      const other = this.home!.localOnly ? undefined : standIn(first, await system.search(standInQuery(first)).catch(() => []));
      if (!other) return [];
      first = online(other);
    }
    return [first, ...items.slice(items.findIndex((it) => it.key === song.key) + 1).filter(this.fits)].slice(0, 100);
  }
  /** This computer is the output from now on. */
  private stay(byHand = false) { this.route = "here"; this.byHand = byHand; }

  /** False when it doesn't play there. Then this computer is the output. */
  private async send(list: Track[], between: boolean, turn: number, route: Route = "automatic"): Promise<boolean> {
    const { room, home, roomItems } = this, name = home!.name, picked = between ? list.slice(0, 1) : list, here = this.route === "here";
    const at = room ? room.position + (room.playing && !room.loading ? now() - room.at : 0) : 0;
    const asking = window.setTimeout(() => { if (turn === this.turn) this.show({ title: `Asking ${name}…`, detail: picked[0].title, icon: "speakers" }); }, 1_200);
    const answer = await (this.sending = this.sending.catch(() => {}).then(() => (turn === this.turn
      ? system.homePut(picked.map((it) => (it.video ? wire(it) : { remote: it.remote })), between, room?.revision ?? "") : null))) as Awaited<ReturnType<typeof system.homePut>> | null;
    clearTimeout(asking);
    if (turn !== this.turn || !answer) return false;
    if ("fault" in answer) {
      this.stay();
      this.show({ title: answer.fault === "silent" ? `${name} doesn’t answer` : `${name} can’t play it`, detail: "It plays here for now", icon: "alert", action: "Try there", stay: 9000, run: () => this.select("home") });
      return false;
    }
    const theirs = !between && room?.playing && roomItems[room.currentIndex] && !this.sent.has(roomItems[room.currentIndex].key);
    this.stop();
    if (this.route === "here" || route !== "automatic") this.route = route;
    this.sent = new Set([...(between ? this.sent : []), ...picked.map((it) => it.key)]);
    this.receive(answer.room);
    if (theirs) this.show({ title: `Playing on ${name}`, detail: `Instead of ${roomItems[room.currentIndex].title}`, icon: "speakers", action: "Undo", stay: 9000, run: () => void this.giveBack(roomItems, room.currentIndex, at) });
    else if (here) this.show({ title: `Playing on ${name}`, detail: picked[0].title, cover: picked[0], action: "Play here", stay: 7000, run: () => this.select("here") });
    return true;
  }
  /** The home gets back what it played, and the music from here goes on here. */
  private async giveBack(list: Track[], index: number, at: number) {
    await this.playHere();
    const from = Math.max(0, Math.min(index, list.length - 100));
    await this.control("set", { tracks: list.slice(from, from + 100).map((it) => (it.video ? wire(it) : { remote: it.remote })) });
    await this.control("skip", { index: index - from, expected: 0, offset: Math.floor(at) });
    this.show({ title: `${this.home!.name} plays its music again`, detail: "Yours goes on here", icon: "speakers" });
  }

  /** Puts songs in the player without a sound, ready for a press of play. */
  prepare(list: Track[]) {
    this.localQueue = list;
    this.index = 0;
    this.here = list[0] ?? null;
    if (!this.here) return;
    this.length = this.here.seconds;
    this.left = 0;
    this.announce();
    this.emit();
  }

  async jump(position: number) {
    if (!this.queue[position]) return;
    if (this.shared) return this.control("select", { index: position });
    this.index = position;
    this.chosen = this.localQueue[position]?.key ?? "";
    this.load();
  }

  private load(from = 0) {
    const song = this.localQueue[this.index];
    if (!song) return;
    this.noteEpisode();
    this.notePlay();
    this.counted = false;
    this.loop(null);
    this.left = null;
    if (this.sleep === "song" && this.here?.key !== song.key) this.sleep = "off";
    if (this.stream && !song.video) system.core({ do: "stop", token: this.token });
    this.here = song;
    this.byCore = false;
    if (this.retried !== song.key) this.retried = "";
    this.failure = null;
    this.length = song.seconds;
    this.resumeAt = from || (song.video?.podcast ? this.episodes[song.video.id] ?? 0 : 0);
    this.spot = { position: this.began = this.resumeAt, at: now() };
    this.wanted = true;
    clearTimeout(this.deadline);
    this.wait(!!song.video);
    if (this.tv) this.cast();
    else if (song.video) {
      this.audio.pause();
      this.loading = true;
      this.token++;
      const token = this.token;
      this.tellCore();
      system.core({ do: "load", token, id: song.video.id });
      this.deadline = window.setTimeout(() => {
        if (this.token === token && this.loading) this.fail("This song took too long to load.");
      }, 55_000);
      void this.quiet.play().catch(() => {});
    } else {
      this.quiet.pause();
      this.audio.pause();
      if (song.saved && system.singer && !this.plain.has(song.key)) {
        this.byCore = this.loading = true;
        this.token++;
        this.tellCore();
        system.core({ do: "file", token: this.token, key: song.key, ext: song.ext, ms: Math.round(this.resumeAt * 1000) });
        this.resumeAt = 0;
        void this.quiet.play().catch(() => {});
      } else if (song.saved) {
        this.loading = false;
        this.audio.src = files.song(song);
        this.audio.currentTime = this.resumeAt;
        this.resumeAt = 0;
        this.audio.volume = this.settings.volume;
        void this.audio.play().catch(() => {});
      } else {
        this.loading = true;
        const token = ++this.token, at = this.resumeAt;
        this.save(song).then(() => {
          if (this.token !== token || !this.wanted) return;
          this.localQueue = this.resolved(this.localQueue);
          this.load(at);
        }, (error) => { if (this.token === token) this.fail(reason(error), `Can’t play “${song.title}”`); });
      }
    }
    this.recent = [song, ...this.recent.filter((it) => it.key !== song.key)].slice(0, 30);
    void system.remember("recent", this.recent);
    this.announce();
    this.emit();
    void this.refill();
  }
  private wait(on: boolean) {
    clearTimeout(this.waiter);
    this.waiting = false;
    if (on) this.waiter = window.setTimeout(() => { if (this.loading && this.wanted) this.set({ waiting: true }); }, 3_000);
  }

  private fail(message: string, title?: string) {
    this.wanted = false;
    this.loading = false;
    this.wait(false);
    this.quiet.pause();
    system.core({ do: "stop", token: this.token });
    // The big player says it under the title. Anywhere else a notice does.
    if (!this.expanded) this.show({ title: title ?? "Playback stopped", detail: message, icon: "alert" });
    this.set({ failure: title ? `${title}. ${message}` : message });
    this.announce();
  }
  /** YouTube doesn't play this song. The music goes on with the next one, unless that keeps happening. */
  private refuse(code?: string | null, message?: string | null) {
    const { title, detail, passing, hiccup } = trouble(this.here!, code, message);
    // A lost connection, say. Nobody needs to hear of it if a second try works.
    if (hiccup && this.wanted && this.retried !== this.here!.key) {
      const at = this.elapsed;
      this.retried = this.here!.key;
      system.core({ do: "stop", token: this.token });
      return this.load(at > 1 ? at : 0);
    }
    if (passing && this.chosen === this.here!.key && this.index + 1 < this.localQueue.length) {
      this.fail(detail, title);
      return this.show({ title, detail, icon: "alert", action: "Next song", run: () => void this.next() });
    }
    if (!passing || this.refused >= 5 || this.index + 1 >= this.localQueue.length) return this.fail(detail, title);
    this.refused++;
    // Otherwise the engine's first word about the next song is still this refusal.
    system.core({ do: "stop", token: this.token });
    this.index++;
    this.load();
    this.show({ title, detail, icon: "alert" });
  }

  /** Asks YouTube for the next two songs while this one plays. A guest has to wait for many songs, counted
   * from when they were asked for, and this way nobody hears it. */
  private ahead() {
    if (this.repeat === "song" || !this.here || this.tv || this.loading || !this.wanted || this.elapsed < 4) return;
    const list = this.localQueue, song = (step: number) => list[this.index + step] ?? (this.repeat === "queue" ? list[(this.index + step) % list.length] : undefined);
    const ids = [...new Set([song(1), song(2)].flatMap((it) => (it?.video && it.key !== this.here!.key ? [it.video.id] : [])))];
    if (!ids.length) return;
    const { from, id, at } = this.asked, again = this.length - this.elapsed < 50 && now() - at > 150;
    if (from === this.here.key && id === ids.join() && !again) return;
    this.asked = { from: this.here.key, id: ids.join(), at: now() };
    for (const it of ids) system.core({ do: "next", id: it });
  }

  /** The music goes on: when the queue runs low, its source finds more. */
  private async refill() {
    const { source } = this, low = () => this.queue.length - this.position <= 4;
    if (!source || this.refilling || !low()) return;
    this.refilling = true;
    const more = await source().catch(() => []);
    this.refilling = false;
    if (this.source !== source || !more.length) return;
    const known = new Set(this.queue.map((it) => it.key)), fresh = more.filter((it) => !known.has(it.key) && !this.unwelcome(it));
    if (!fresh.length) return;
    if (this.shared) return void this.control("add", { tracks: fresh.map((it) => (it.video ? wire(it) : { remote: it.remote })) });
    // It had already come to its end while more was on its way.
    const over = !!this.here && !this.wanted && !this.failure && this.length > 0 && this.elapsed >= this.length - 0.1;
    this.append(fresh);
    if (over) { this.index++; this.load(); }
  }
  private append(songs: Track[]) {
    this.localQueue = [...this.localQueue, ...songs];
    if (this.tv) for (const { video } of songs) if (video) { this.tvList.push(video.id); void this.toTV("add", video.id); }
    this.emit();
  }

  /** Keeps where an episode was left, to go on from there. */
  private noteEpisode(done = false) {
    const id = this.here?.video?.podcast && this.here.video.id, at = this.elapsed;
    if (!id || (this.loading && !done)) return;
    this.noted = now();
    const { [id]: _, ...rest } = this.episodes, keep = !done && at > 30 && this.length > 0 && at < this.length * 0.95;
    this.episodes = keep ? Object.fromEntries([...Object.entries(rest), [id, Math.floor(at)]].slice(-200)) : rest;
    void system.remember("episodes", this.episodes);
  }

  private hear(event: CoreEvent) {
    if (event.singer !== undefined) {
      const seeking = event.singer === 1;
      if (seeking !== this.seeking) this.set({ seeking });
      return;
    }
    if (event.gone) {
      if (this.stream && (this.wanted || this.loading)) this.fail("Playback stopped. Press play to try again.");
      return;
    }
    if (!this.stream || event.token !== this.token) return;
    if (event.duration && event.duration > 0) this.length = event.duration / 1000;
    if (event.position != null && event.position >= 0 && !this.resumeAt) {
      // Small delivery jitter must not make the lyrics stutter; a seek jumps at once.
      const heard = event.position / 1000, drift = this.elapsed - heard;
      this.spot = { position: Math.abs(drift) < 0.2 && this.wanted && !this.loading ? heard + drift * 0.85 : heard, at: now() };
    }
    if (!event.state) {
      this.ahead();
      if (this.here?.video?.podcast && now() - this.noted > 10) this.noteEpisode();
      return;
    }
    const at = this.elapsed;
    if (event.state === "ready") {
      clearTimeout(this.deadline);
      this.wait(false);
      this.loading = false;
      this.refused = 0;
      this.spot = { position: at, at: now() };
      if (this.resumeAt) { const to = this.resumeAt; this.resumeAt = 0; this.seek(to); return; }
    } else if (event.state === "buffering") {
      this.spot = { position: at, at: now() };
      this.loading = true;
    } else if (event.state === "ended") {
      this.loading = false;
      this.ended();
      return;
    } else if (event.state === "error") {
      // A file the engine can't read plays in the page instead.
      if (this.byCore) { this.plain.add(this.here!.key); const from = this.elapsed; this.byCore = false; return this.load(from); }
      this.refuse(event.code, event.message);
      return;
    } else return;
    this.announce();
    this.emit();
  }

  private ended() {
    if (this.here && this.length > 40) taste.learn(this.here, "finish");
    this.noteEpisode(true);
    this.notePlay(true);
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
    if (this.left !== null) { const at = this.left; this.left = null; this.load(at); return; }
    if (this.failure || (this.stream && this.length > 0 && this.elapsed >= this.length - 0.1)) { this.load(); return; }
    this.wanted = true;
    if (this.tv) { this.spot.at = now(); void this.toTV("resume"); void this.quiet.play().catch(() => {}); } else if (this.stream) {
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
    this.noteEpisode();
    if (this.tv) void this.toTV("pause");
    else if (this.stream) system.core({ do: "pause", token: this.token });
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
    this.noteEpisode();
    this.notePlay();
    this.wait(false);
    if (this.stream && !this.tv) system.core({ do: "stop", token: this.token });
    this.token++;
    clearTimeout(this.deadline);
    this.audio.pause();
    this.audio.removeAttribute("src");
    this.quiet.pause();
    this.setSleep("off");
    this.loop(null);
    this.byCore = false;
    this.here = null;
    this.localQueue = [];
    this.wanted = this.loading = false;
    this.failure = null;
  }

  next() {
    if (this.playing && !this.buffering && this.elapsed > 1 && this.elapsed < 25 && this.current && !this.current.video?.podcast) {
      taste.learn(this.current, "skip");
      dislikes.skipped(this.current);
    }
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
    if (this.left !== null) this.left = target;
    else if (this.tv) void this.toTV("seek", target);
    else if (this.stream) system.core({ do: "seek", token: this.token, ms: Math.round(target * 1000) });
    else if (this.here) this.audio.currentTime = target;
    this.announce();
    this.emit();
  }

  private volumes = 0;
  setVolume(level: number, done: boolean) {
    if (this.shared) { if (done) void this.control("setGain", { gain: level }); return; }
    if (this.tv) { this.tvVolume = level; this.emit(); if (done) void this.toTV("volume", level * 100); return; }
    this.settings = { ...this.settings, volume: level };
    this.audio.volume = level;
    // One change a frame is plenty for the engine.
    cancelAnimationFrame(this.volumes);
    this.volumes = requestAnimationFrame(() => system.core({ do: "volume", level }));
    if (done) this.change("volume", level); else this.emit();
  }

  // ---- The singer

  /** Whether this song's singer can be turned down where it sounds */
  get singable() {
    if (!this.current || this.current.video?.podcast || this.tv) return false;
    return this.shared ? this.room!.voice !== undefined : !!system.singer && !this.plain.has(this.current.key);
  }
  private get heardSinger() { return this.singer.on ? this.singer.level : 1; }
  private readers = 0;
  /** What the engine needs to know before a song starts */
  private tellCore() {
    system.core({ do: "volume", level: this.settings.volume });
    this.tellSinger();
  }
  private tellSinger() {
    if (system.singer) system.core({ do: "singer", level: this.shared ? 1 : this.heardSinger, ready: !this.shared && this.readers > 0 });
  }
  setSinger(on: boolean, level = this.singer.level) {
    this.set({ singer: { on, level: Math.min(1, Math.max(0, level)) } });
    if (this.shared) void this.sendVoice(); else this.tellSinger();
  }
  /** While the slider is drawn many values come by. One is on its way, and of the others only the last follows. */
  private voiceWanted: number | null = null;
  private async sendVoice() {
    const first = this.voiceWanted === null;
    this.voiceWanted = this.heardSinger;
    if (!first) return;
    try {
      for (let value: number | null = null; value !== this.voiceWanted;) {
        value = this.voiceWanted;
        this.receive(await system.control("setVoice", { voice: value }));
      }
    } catch (error) { this.problem("The home server did not do that", error); }
    this.voiceWanted = null;
  }
  private wasShared = false;
  /** Where the music sounds may have changed: the listener's choice goes along with it. What others at home chose shows here. */
  private followSinger() {
    const voice = this.shared ? this.room!.voice : undefined;
    if (this.shared !== this.wasShared) {
      this.wasShared = this.shared;
      this.tellSinger();
      if (voice !== undefined && this.singer.on && voice >= 0.995) return void this.sendVoice();
    }
    if (voice === undefined || this.voiceWanted !== null || Math.abs(voice - this.heardSinger) < 0.005) return;
    this.singer = { on: voice < 0.995, level: voice < 0.995 ? voice : this.singer.level };
  }
  /** Lyrics are on the screen: looking for the voice now makes it go at once when it is turned down. */
  reading(more: 1 | -1) { this.readers += more; this.tellSinger(); }
  private before = { on: false, level: 0 };
  /** Across the whole window, with the singer as quiet as can be. Closing it gives everything back. */
  setKaraoke(on: boolean) {
    if (on === this.karaoke || (on && !this.current)) return;
    this.set({ karaoke: on });
    if (on) { this.before = this.singer; if (this.singable) this.setSinger(true, 0); } else this.setSinger(this.before.on, this.before.level);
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

  // ---- A TV plays the video in its own YouTube app, and this is its remote control

  async findTVs() {
    if (this.looking) return;
    this.set({ looking: true });
    const found = await system.tvFind().catch(() => []);
    this.set({ tvs: found, looking: false });
  }
  async linkTV(code: string) {
    const tv = await system.tvLink(code);
    this.linked = [tv, ...this.linked.filter((it) => it.id !== tv.id)].slice(0, 12);
    void system.remember("tvs", this.linked);
    this.emit();
    await this.connectTV(tv);
  }
  forgetTV(tv: TV) {
    this.linked = this.linked.filter((it) => it.id !== tv.id);
    void system.remember("tvs", this.linked);
    if (this.tv?.id === tv.id) this.leaveTV(); else this.emit();
  }
  async connectTV(tv: TV) {
    if (this.reaching) return;
    this.set({ reaching: tv.id });
    try { await system.tvConnect(tv); } catch (error) {
      this.set({ reaching: null });
      this.problem(`Couldn’t reach ${tv.name}`, error);
      return;
    }
    const at = this.stream ? this.elapsed : 0, song = this.shared ? null : this.here, playing = this.playing;
    if (this.stream && !this.shared && !this.tv) system.core({ do: "stop", token: this.token++ });
    this.audio.pause();
    this.set({ tv, reaching: null, advert: false });
    this.show({ title: "Connected", detail: `${tv.name} plays the videos now`, icon: "tv" });
    if (!song?.video) { if (this.here) this.stop(); this.announce(); this.emit(); return; }
    this.localQueue = this.localQueue.filter((it) => it.video);
    this.index = this.localQueue.findIndex((it) => it.key === song.key);
    if (playing) this.load(at); else { this.spot = { position: at, at: now() }; this.left = at; this.emit(); }
  }
  /** The song comes back here, paused where the TV was. */
  leaveTV(lost = false) {
    const { tv } = this;
    if (!tv) return;
    const at = this.elapsed;
    clearTimeout(this.tvEnd);
    this.wait(false);
    if (!lost) { if (this.wanted) void system.tvDo("pause").catch(() => {}); void system.tvDo("close").catch(() => {}); }
    this.quiet.pause();
    this.noteEpisode();
    this.tv = this.tvWant = null;
    this.advert = this.wanted = this.loading = false;
    this.spot = { position: at, at: now() };
    this.left = this.here ? at : null;
    if (lost) this.show({ title: `${tv.name} is gone`, detail: "The song waits here where it was.", icon: "alert" });
    this.announce();
    this.emit();
  }
  /** Where a song that came back from the TV starts here. */
  private left: number | null = null;

  private async toTV(action: Parameters<typeof system.tvDo>[0], ...values: unknown[]) {
    try { await system.tvDo(action, ...values); } catch (error) { if (this.tv) this.problem(`${this.tv.name} didn’t do that`, error); }
  }
  /** The queue goes to the TV, which plays on by itself even without us. */
  private cast() {
    const ids = this.localQueue.flatMap((it) => it.video?.id ?? []), id = this.here!.video!.id;
    this.audio.pause();
    clearTimeout(this.tvEnd);
    this.loading = true;
    this.advert = false;
    this.tvList = ids;
    this.tvWant = id;
    void this.quiet.play().catch(() => {});
    void this.toTV("play", ids, this.index, this.resumeAt);
    this.tvFrom = this.resumeAt;
    this.spot = { position: this.resumeAt, at: now() };
    this.resumeAt = 0;
    setTimeout(() => {
      if (!this.tv || this.tvWant !== id) return;
      this.tvWant = null;
      if (this.loading) this.problem(`${this.tv.name} hasn’t started the video`);
    }, 12_000);
  }
  private hearTV(event: TVEvent) {
    if (!this.tv) return;
    if (event.gone) return this.leaveTV(true);
    if (event.volume !== undefined) this.tvVolume = event.volume / 100;
    if (event.video && this.tvWant && event.video !== this.tvWant) return this.emit();
    if (event.video) this.tvWant = null;
    if (!this.here || this.tvWant) return this.emit();
    if (event.video && event.video !== this.here.video?.id) {
      // It went on by itself. What comes next here may have changed since it got its list.
      clearTimeout(this.tvEnd);
      const after = this.localQueue[this.index + 1];
      if (this.sleep === "song" || this.repeat === "song" || (after?.video && after.video.id !== event.video)) {
        const quiet = this.sleep === "song";
        this.ended();
        if (quiet) void this.toTV("pause");
        return;
      }
      const at = this.localQueue.findIndex((it, i) => i > this.index && it.video?.id === event.video);
      if (at < 0) return this.emit(); // someone else chose this one
      if (this.length > 40) taste.learn(this.here, "finish");
      this.noteEpisode(true);
      this.notePlay(true);
      this.counted = false;
      this.began = 0;
      this.index = at;
      this.here = this.localQueue[at];
      this.length = this.here.seconds;
      this.spot = { position: 0, at: now() };
      this.recent = [this.here, ...this.recent.filter((it) => it.key !== this.here!.key)].slice(0, 30);
      void system.remember("recent", this.recent);
      void this.refill();
    }
    // Before and after an advert the TV still tells the advert's length and time.
    const told = (event.duration ?? 0) / 1000, whole = this.here.seconds, other = told > 0 && (whole ? Math.abs(told - whole) > Math.max(5, whole * 0.03) : told < 90);
    if (told && !other) this.length = told;
    if (event.position !== undefined && !other) {
      let at = event.position / 1000;
      if (told && this.tvFrom !== null) {
        // A TV that already had this video goes on where it was instead.
        if (Math.abs(at - this.tvFrom) > 5) { at = this.tvFrom; void this.toTV("seek", at); }
        this.tvFrom = null;
      }
      this.spot = { position: at, at: now() };
    }
    else if (event.playing !== undefined) this.spot = { position: this.elapsed, at: now() };
    if (event.advert !== undefined) this.advert = event.advert;
    if (event.ended) {
      // It says so between two songs as well, so the last word is what comes in the next seconds.
      clearTimeout(this.tvEnd);
      this.tvEnd = window.setTimeout(() => { if (this.tv) this.ended(); }, this.index + 1 < this.localQueue.length ? 5_000 : 600);
    } else if (event.playing !== undefined) {
      if (event.playing) clearTimeout(this.tvEnd);
      this.wanted = event.playing;
      this.loading = !!event.loading;
      if (!this.loading) this.wait(false);
      if (this.wanted) void this.quiet.play().catch(() => {}); else this.quiet.pause();
    }
    this.announce();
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
    if (this.tv && !song.video) return this.problem("Your own files play only here");
    const queue = this.localQueue.filter((it, i) => i <= this.index || it.key !== song.key);
    if (!next && queue.length === this.localQueue.length) this.append([song]);
    else { queue.splice(next ? this.index + 1 : queue.length, 0, song); this.localQueue = queue; }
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
    if (liked) { taste.learn(song, "like"); dislikes.remove(song.key); }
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

  // ---- Dislikes

  /** A song that never comes up by itself. A favourite may, unless you disliked that very song. */
  unwelcome = (song: Track) => this.hidden.has(song.key) || dislikes.has(song.key) || (dislikes.never(song) && !this.liked(song));
  /** Sets what you like against the dislikes, as it is now. */
  weigh() { dislikes.loving(new Map(fondness(this.known).artists.map(([by, { points }]) => [by, Math.min(12, points)]))); }
  dislike(song: Track) {
    if (song.video?.podcast) return;
    const liked = this.liked(song);
    if (liked) this.heart(song);
    this.weigh();
    dislikes.add(song);
    taste.learn(song, "hide");
    const gone = dislikes.gone(song.artist);
    this.leaveOut();
    this.show({ title: gone ? `No more ${song.artist}` : "It won’t come up again", detail: gone ? "You disliked several of these" : "Songs like it come up less", cover: song, action: "Undo", run: () => {
      dislikes.remove(song.key);
      if (liked && !this.liked(song)) this.heart(song); else this.emit();
    } });
    // Its kind: what YouTube would play after it
    void (async () => {
      const from = song.video ?? (await system.search(`${song.title} ${song.artist}`))[0], kin = from ? await system.neighbours(from.id) : [];
      if (dislikes.has(song.key)) { dislikes.learn(song.key, kin.map(online)); this.emit(); }
    })().catch(() => { /* no similar songs right now */ });
  }
  turnOff({ artist, ...song }: Track) {
    dislikes.off(artist);
    this.leaveOut();
    this.show({ title: `No more ${artist}`, detail: "Allow it again in Settings", cover: { artist, ...song }, action: "Undo", run: () => this.turnOn(artist) });
  }
  turnOn(artist: string) { dislikes.on(artist); this.emit(); }
  allow(key: string) { dislikes.remove(key); this.emit(); }
  /** What is unwelcome now leaves the queue. The song that plays gives way to the next. */
  private leaveOut() {
    // In a list you chose, only the disliked songs themselves
    const goes = this.source ? this.unwelcome : (song: Track) => dislikes.has(song.key), { here, index } = this;
    if (this.shared) {
      if (goes(this.current!)) void this.control(this.queue.length > this.position + 1 ? "next" : "stop");
    } else if (here && this.localQueue.length) {
      const later = this.localQueue.slice(index + 1).filter((it) => !goes(it)), gone = goes(here);
      if (gone && !later.length) this.stop();
      else {
        this.localQueue = [...this.localQueue.slice(0, index), ...(gone ? [] : [here]), ...later];
        if (gone && this.wanted) this.load(); else if (gone) this.standBy(later[0]);
      }
      this.announce();
    }
    this.emit();
  }
  /** Puts this song in the player, paused at its start. */
  private standBy(song: Track) {
    this.noteEpisode();
    this.notePlay();
    this.loop(null);
    if (this.stream && !this.tv) system.core({ do: "stop", token: this.token });
    this.token++;
    this.byCore = false;
    this.audio.pause();
    this.here = song;
    this.failure = null;
    this.loading = false;
    this.length = song.seconds;
    this.spot = { position: 0, at: now() };
    this.left = 0;
  }

  unhide() { this.hidden = new Set(); void system.remember("hidden", []); this.emit(); }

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
      const answer = await system.homePlaylists(before.listener, {
        changes: before.lists.filter((it) => before.dirty.includes(it.id)).map((it) => ({ ...it, tracks: it.tracks.map(wire) })), deleted: before.deleted,
        house: this.house.version, ...(this.settings.sharePlaylists && { about: { mixes: await this.mixesToShare() } }),
      });
      const lists = Array.isArray(answer) ? answer : answer.own;
      this.keepHouse(Array.isArray(answer) ? { version: "" } : answer.house);
      if (this.shelf === before) {
        this.shelf = { ...before, lists, dirty: [], deleted: [] };
        void system.remember("shelf", this.shelf);
        this.emit();
      } else setTimeout(() => void this.syncPlaylists(), 300);
    } catch { /* they wait for the next connection */ }
    this.syncing = false;
  }

  /** The others at home. Their lists can be played and kept, not changed. */
  get housemates(): Housemate[] { return this.house.members ?? []; }
  theirs(id: string): { list: Playlist; by: string } | undefined {
    for (const it of this.housemates) { const list = [...it.lists, ...it.mixes].find((one) => one.id === id); if (list) return { list, by: it.name }; }
  }
  private keepHouse(house: House) {
    if (house.version === this.house.version && (!house.members || !house.version)) return;
    this.house = house;
    void system.remember("household", house);
    this.emit();
  }
  /** The mixes as the others at home get them, each always under the same id. */
  private async mixesToShare(): Promise<Playlist[]> {
    return Promise.all(this.made.filter((it) => it.tracks.length).slice(0, 12).map(async (mix) => {
      const mark = [...new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(this.shelf.listener + mix.id)))].slice(0, 16).map((it) => it.toString(16).padStart(2, "0")).join("");
      return { id: mark.replace(/^(.{8})(.{4})(.{4})(.{4})(.{12})$/, "$1-$2-$3-$4-$5").toUpperCase(), name: mix.name.slice(0, 80), detail: mix.why.slice(0, 280), tracks: mix.tracks.map(wire), picks: [] };
    }));
  }
  keepList(list: Playlist) {
    const id = crypto.randomUUID().toUpperCase();
    if (this.savePlaylist({ ...list, id, picks: [] }))
      this.show({ title: "Kept as a playlist", detail: list.name, icon: "check", action: "Open", run: () => this.go("library", { kind: "playlist", id }) });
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
        if (this.online) this.lost();
        // It may only have moved to another address.
        void this.lookForHomes();
        await new Promise((done) => setTimeout(done, 4000));
      }
    }
  }
  /** The home is out of reach. What it played can go on here, unless the song is only there. */
  private lost() {
    const at = this.elapsed, name = this.home!.name, on = this.shared && this.playing;
    const list = on ? this.roomItems.slice(this.room!.currentIndex).filter((it, i) => !!it.video || !!it.saved || !i) : [], [song] = list;
    this.online = false;
    this.room = null;
    this.roomItems = [];
    this.emit();
    this.readLyrics();
    if (song?.video || song?.saved) this.show({ title: `${name} is out of reach`, detail: "The music can go on here", icon: "speakers", action: "Play here", stay: 9000, run: () => {
      this.localQueue = this.resolved(list);
      this.index = 0;
      this.source = null;
      this.stay();
      this.load(at);
    } });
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
    if (old && this.settings.sharedNotices && !this.roomBusy && value.tracks && old.tracks && value.tracks.length > old.tracks.length && old.tracks.every((it, i) => it.key === value.tracks![i].key))
      this.show({ title: "Added to shared queue", detail: value.tracks.at(-1)!.title, cover: value.tracks.at(-1) });
    // Music that plays here isn't taken away by a home that comes into reach or begins to play.
    if (this.shared && this.here) {
      if (!this.wanted) this.stop();
      else {
        this.stay();
        this.show({ title: `${this.home!.name} is here`, detail: "Your music stays here", icon: "speakers", action: "Play there", stay: 7000, run: () => this.select("home") });
      }
    }
    if (this.shared) void this.refill();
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
    const items = this.resolved(songs).filter(this.fits).slice(0, 100);
    if (!items.length) return this.problem(songs.length === 1 ? "Only this computer has this song." : "Only this computer has these songs.");
    if (!this.room?.playing || this.sent.has(this.roomItems[this.room.currentIndex]?.key)) for (const it of items) this.sent.add(it.key);
    await this.control(next ? "insert" : "add", { tracks: items.map((it) => (it.video ? wire(it) : { remote: it.remote })) });
    this.show({ title: next ? "Playing next at home" : "Added at home", detail: items[0].title, cover: items[0] });
  }
  select(route: Route) {
    if (route === "here" && this.shared) return void this.playHere();
    if (route !== "here" && this.online && this.here && this.wanted && !this.tv) return void this.playThere(route);
    this.leaveTV();
    if (route === "here") this.stay(true); else this.route = route;
    if (this.shared && this.here) this.stop();
    this.announce();
    this.emit();
  }
  async pair(code: string) { await system.pair(code); await this.joined(); }

  // ---- A home that is there says so itself

  private searching = false;
  private async lookForHomes() {
    if (this.searching) return;
    this.searching = true;
    const { homes, mine } = await system.homeLook().catch(() => ({ homes: [], mine: false }));
    this.searching = false;
    // One lost answer doesn't mean that a home is gone.
    for (const home of homes) this.sighted.set(home.id, { home, at: now() });
    for (const [id, { at }] of this.sighted) if (now() - at > 50) this.sighted.delete(id);
    const near = [...this.sighted.values()].map((it) => it.home).sort((a, b) => a.name.localeCompare(b.name));
    if (JSON.stringify(near) !== JSON.stringify(this.homes)) this.set({ homes: near });
    if (mine && this.home && !this.online) void this.follow();
    this.offerHome();
  }
  private offerHome() {
    const home = this.homes.find((it) => (this.offers[it.id] ?? 0) < 3);
    if (this.home || !home || !this.opened || this.offered) return;
    this.offered = true;
    this.offers = { ...this.offers, [home.id]: (this.offers[home.id] ?? 0) + 1 };
    void system.remember("homeOffers", this.offers);
    this.show({ title: `${home.name} is here`, detail: "Join its music and speakers", icon: "speakers", action: "Join", stay: 9000, run: () => void this.join(home) });
  }
  async join(home: NearHome, code?: string) {
    if (this.joining) return;
    if (!home.open) return this.open({ kind: "settings", at: "home" });
    this.set({ joining: home.id });
    const from = this.sheet, back = from?.kind === "code" ? from.back : from?.kind === "settings" ? from : undefined;
    try {
      const answer = await system.homeJoin(home.id, code);
      if ("ask" in answer) this.open({ kind: "code", home, back, fault: code ? answer.ask : undefined });
      else { if (from?.kind === "code") this.open(back ?? null); await this.joined(); }
    } catch (error) {
      if (from?.kind === "code") this.open({ ...from, fault: String((error as Error).message).replace(/^.*?Error: /, "") });
      else this.problem(`Couldn’t join ${home.name}`, error);
    }
    this.set({ joining: null });
  }
  /** Music that plays here isn't taken away by joining. */
  private async joined() {
    const busy = this.playing;
    // The first exchange with a home replaces the playlists here by the home's. So all of them go along.
    if (!this.home) {
      this.shelf = { ...this.shelf, dirty: this.shelf.lists.map((it) => it.id), deleted: [] };
      this.hearts = { ...this.hearts, version: -1, aliases: null };
      void system.remember("shelf", this.shelf);
    }
    this.home = (await system.start()).home;
    this.sighted.clear();
    this.homes = [];
    if (busy) this.stay(); else this.route = "automatic";
    this.online = false;
    void this.follow();
    const { name } = this.home!;
    this.show(busy ? { title: `Joined ${name}`, detail: "Your music stays here", icon: "speakers", action: "Play there", stay: 7000, run: () => this.select("home") }
      : { title: `Joined ${name}`, detail: "Its music plays on its speakers", icon: "speakers", action: "Play here", stay: 7000, run: () => this.select("here") });
  }

  /** The home takes the music over, at the same second. What played there before can be brought back. */
  private async playThere(route: Route) {
    const song = this.here!, turn = ++this.turn, { home } = this;
    const list = await this.forHome(song, this.localQueue.slice(this.index));
    if (turn !== this.turn || this.here !== song) return;
    if (!list.length) {
      this.route = route;
      if (this.shared) this.stop();
      else if (this.wanted) this.show({ title: "This song only plays here", detail: `${home!.name} plays what you choose next`, icon: "speakers" });
      return this.emit();
    }
    // It went on here until the home answered.
    const at = () => this.elapsed;
    let second = at();
    const watch = window.setInterval(() => { if (this.here === song) second = at(); }, 200);
    const went = await this.send(list, false, turn, route);
    clearInterval(watch);
    if (went && second > 1) await this.control("skip", { index: 0, expected: 0, offset: Math.round(second) });
  }

  /** Takes the sound off the home: the song goes on here, at the same second. Nothing changes there. */
  async playHere() {
    const song = this.followed, { home } = this;
    if (!song || !home || this.fetching) return;
    if (!song.video && !song.saved) {
      this.set({ fetching: true });
      try { await this.save(song); } catch (error) { this.set({ fetching: false }); return this.problem(`Can’t play “${song.title}” here`, error); }
      this.set({ fetching: false });
      if (this.followed?.key !== song.key) return void this.playHere();
    }
    const at = this.elapsed, on = this.playing;
    this.localQueue = this.resolved(this.roomItems.slice(this.room!.currentIndex)).filter(this.playable);
    this.index = 0;
    this.source = null;
    this.stay(true);
    if (on) this.load(at);
    else {
      [this.here] = this.localQueue;
      this.length = this.here.seconds;
      this.spot = { position: at, at: now() };
      this.left = at;
    }
    this.announce();
    this.emit();
    this.show({ title: on ? "Playing here now" : "The song waits here", detail: on ? `${home.name} plays on` : undefined, icon: "computer",
      ...(on && { action: "Pause it there", stay: 7000, run: () => void this.control("stop") }) });
  }
  async unpair() {
    await system.forgetHome();
    this.following++;
    this.tracks = this.tracks.filter((it) => it.saved).map((it) => ({ ...it, remote: null }));
    this.hearts = { ...this.hearts, version: -1, aliases: null };
    this.set({ home: null, online: false, room: null });
    this.keepHouse({ version: "" });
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
    if (song?.video?.podcast) this.set({ lyricFailure: "Episodes have no lyrics." });
    else if (song && !known) void this.find(song, key);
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
    system.onTV((event) => this.hearTV(event));
    system.onCommand((action) => { if (action === "toggle") this.toggle(); else if (action === "next") void this.next(); else void this.previous(); });
    // The last message can come after the import itself has ended.
    system.onImporting((done, all) => { if (done < all && this.busy?.startsWith("Importing")) this.set({ busy: `Importing ${done + 1} of ${all}` }); });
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
    system.playing(this.playing && !this.shared && !this.tv, song?.title);
  }

  playOnline(video: Video, results: Video[]) { return this.play(online(video), results.map(online)); }
}

export const app = new Musyca();
export function useApp() { useSyncExternalStore(app.subscribe, app.snapshot); return app; }
