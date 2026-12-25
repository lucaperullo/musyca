import lengths from "../../../website/demo/songs/songs.json";
import type { Bridge, CoreEvent, Playlist, Room, Track, Video } from "../model";

/** The system side of the website's demo: the same app, eight songs made for it, and nothing that
 * leaves the page. */
const songs: [name: keyof typeof lengths, title: string, artist: string, cover: number][] = [
  ["porch-light", "Porch Light", "The Slow Harbour", 1], ["weather", "Weather", "Tin Roof Choir", 2],
  ["paper-boats", "Paper Boats", "Night Ferry", 3], ["groove-study", "Groove Study", "Musyca", 4],
  ["first-light", "First Light", "Mirko and the Hours", 5], ["half-moon", "Half Moon", "Ilse Marten", 6],
  ["open-doors", "Open Doors", "Casa Nove", 7], ["low-hills", "Low Hills", "Anna Verdi Trio", 8],
];
export const tracks: Track[] = songs.map(([key, title, artist]) => ({ key, title, artist, ext: "mp3", seconds: lengths[key], saved: true, cover: true }));
const covers = Object.fromEntries(songs.map(([key, , , cover]) => [key, cover]));

/** Lines that start with a bar of the song, from its fifth on. */
const verse = (beats: number, ...lines: string[]) => ({
  lrc: lines.map((line, i) => { const at = (4 + i) * (240 / beats) + 0.15; return `[${String(Math.floor(at / 60)).padStart(2, "0")}:${(at % 60).toFixed(2).padStart(5, "0")}]${line}`; }).join("\n"),
  duration: 200,
});
const words = {
  "porch-light": verse(84, "The kettle sings before the light", "And every cup is cold", "We leave the door unlocked all night", "For stories to be told", "", "A moth goes round the yellow bulb",
    "It thinks it’s found the moon", "The road is long, the radio’s low", "And you’ll be turning soon", "", "So leave the porch light burning", "Leave the porch light on", "I’ll know the house from half a mile", "And sing you one more song"),
  "paper-boats": verse(96, "I folded up the morning news", "And set it on the tide", "A headline for a little sail", "With nobody inside", "", "", "It rode the gutter past the shop", "It turned beneath the bridge",
    "I ran along to see it go", "As far as Miller’s Ridge", "", "Paper boats, paper boats", "You never ask me why", "You only need a little rain", "And someone passing by"),
  "half-moon": verse(66, "Half a moon is half enough", "To find the kitchen by", "Half a song is half a word", "And half a lullaby", "", "Hold the other half for me", "Until the clouds are through", "Everything I left unsaid", "Is on its way to you"),
};
const list = (id: string, name: string, ...picks: number[]): Playlist => ({ id, name, detail: "", tracks: picks.map((i) => tracks[i]), picks: [] });

/** The demo's own catalogue: more songs by the same made-up artists. Each one sounds like the song whose
 * sleeve it has. */
const more: [title: string, song: number][] = [
  ["Harbour at Six", 2], ["Old Harbour Road", 0], ["Harbour Bells", 6], ["No Harbour Tonight", 1], ["Second Kettle", 7], ["Slate and Copper", 5], ["Lamp Room", 4],
  ["Eleven Stairs", 1], ["Postcards from Upstairs", 0], ["Quiet Engine", 3], ["The Tall Grass", 7], ["Window Seat", 4], ["Blue Enamel", 2], ["A Key Under the Mat", 6],
  ["Snow on the Wires", 5], ["Sunday Is a Room", 7], ["Low Tide Letter", 2], ["Copper Beech", 6],
];
export const catalogue: Video[] = more.map(([title, song]) => ({
  id: title.toLowerCase().replaceAll(" ", "-"), title, artist: tracks[song].artist, art: tracks[song].key, length: `${Math.floor(tracks[song].seconds / 60)}:${String(Math.floor(tracks[song].seconds % 60)).padStart(2, "0")}`,
}));

/** What the playback engine does in the app, for the catalogue's songs. */
export const engine = new Audio();
let token = 0, hear: (event: CoreEvent) => void = () => {};
const tell = (state?: string) => hear({ token, state, position: engine.currentTime * 1000, duration: (engine.duration || 0) * 1000 });
engine.muted = true;
engine.addEventListener("playing", () => tell("ready"));
engine.addEventListener("ended", () => tell("ended"));
engine.addEventListener("error", () => { if (engine.hasAttribute("src")) hear({ token, state: "error", message: "This song could not be played." }); });
setInterval(() => { if (!engine.paused) tell(); }, 250);
function core(command: Record<string, unknown>) {
  if (command.do === "volume") { engine.volume = command.level as number; return; }
  if (command.do === "load") {
    token = command.token as number;
    engine.src = `songs/${catalogue.find((it) => it.id === command.id)?.art ?? command.id}.mp3`;
  }
  if (command.token !== token) return;
  if (command.do === "load" || command.do === "play") void engine.play().catch(() => {});
  else if (command.do === "seek") engine.currentTime = (command.ms as number) / 1000;
  else engine.pause();
}

const online = (video: Video): Track => ({ key: "yt-" + video.id, title: video.title, artist: video.artist, ext: "stream", seconds: lengths[video.art as keyof typeof lengths], video });
const shuffled = <T,>(items: T[]) => items.map((it) => [Math.random(), it] as const).sort((a, b) => a[0] - b[0]).map(([, it]) => it);
const matches = (song: Track, text: string) => `${song.title} ${song.artist}`.toLowerCase().includes(text.trim().toLowerCase());

const mix = (id: string, name: string, why: string, own: number[], found: number[]) => ({ id, name, why, made: 0, tracks: [...own.map((i) => tracks[i]), ...found.map((i) => online(catalogue[i]))] });
const memory = {
  settings: { launchSound: false, openedBefore: true, volume: 0.8 }, tracks,
  hearts: { songs: [tracks[0], tracks[2], online(catalogue[5]), tracks[5], online(catalogue[1])], version: -1, aliases: null, pending: [] },
  shelf: { listener: "demo", lists: [list("A", "Slow Sunday", 0, 1, 2, 3), list("B", "Night drive", 3, 5, 6, 4), list("C", "Kitchen radio", 7, 6, 4, 5)], dirty: [], deleted: [] },
  plays: [], mixes: { day: new Date().toDateString(), list: [
    mix("repeat", "On repeat", "What you play most right now", [2, 0, 5, 3, 7, 1], [3, 8]),
    mix("artist:nightferry", "Night Ferry and more", "Because you like Night Ferry", [4, 2, 6], [0, 12, 16, 3, 10, 6, 14, 9, 5]),
    mix("new", "New for you", "Artists you don’t know yet", [6], [13, 17, 2, 4, 10, 15, 7, 11, 5, 8, 1]),
    mix("day", "Your evenings", "What you play at this time", [7, 4, 1], [15, 6, 11, 9, 16, 0, 12, 14, 2]),
  ] },
  lyrics: { ...Object.fromEntries(tracks.map((track) => [track.key, { plain: "Instrumental" }])), ...words },
};
/** A home like the ones people can run: its own queue, on its own speakers. */
export const house = { near: false, joined: false, speakers: new Audio() };
house.speakers.muted = true;
type Order = { sequence?: number; index?: number; to?: number; offset?: number; gain?: number; tracks?: Track[] };
type Wishes = { changes: { song: Track; liked: boolean }[]; imports: Track[] };
const shared = tracks.map((track): Track => ({ ...track, remote: track.key })), own = (song: Track) => tracks.find((it) => it.key === song.key) ?? song;
const room = { playing: false, currentIndex: 0, gain: 0.6, sequence: 1, tracks: [] as Track[] };
let waiting: (() => void)[] = [], lists: Playlist[] = [], hearts: Track[] = [];
const state = (): Omit<Room, "at"> => ({ ...room, tracks: [...room.tracks], position: house.speakers.currentTime, queue: room.tracks.map((it) => it.key), revision: String(room.sequence) });
function changed() { room.sequence++; for (const go of waiting.splice(0)) go(); return state(); }
function put(index: number, at = 0) {
  const song = room.tracks[index];
  room.currentIndex = Math.max(0, Math.min(index, room.tracks.length - 1));
  if (!song) { room.playing = false; return house.speakers.pause(); }
  house.speakers.src = `songs/${song.video?.art ?? song.key}.mp3`;
  house.speakers.currentTime = at;
  if (room.playing) void house.speakers.play().catch(() => {});
}
house.speakers.addEventListener("ended", () => { put(room.currentIndex + 1); changed(); });
async function control(action: string, { sequence, index = 0, to = 0, offset = 0, gain = room.gain, tracks: sent = [] }: Order = {}) {
  if (!house.joined) throw new Error("No home server.");
  const songs = sent.map((it) => shared.find((mine) => mine.remote === it.remote) ?? it), { currentIndex: at } = room;
  if (action === "status") return state();
  if (action === "follow") {
    if (sequence === room.sequence) await new Promise<void>((done) => { waiting.push(done); setTimeout(done, 15_000); });
    if (!house.joined) throw new Error("No home server.");
    return state();
  }
  if (action === "start") { room.playing = true; void house.speakers.play().catch(() => {}); }
  else if (action === "stop") { room.playing = false; house.speakers.pause(); }
  else if (action === "setGain") room.gain = gain;
  else if (action === "skip") put(index, offset);
  else if (action === "select") { room.playing = true; put(index); }
  else if (action === "set") { room.tracks = songs; room.playing = true; put(0); }
  else if (action === "now") { room.tracks.splice(at + 1, 0, ...songs); room.playing = true; put(at + 1); }
  else if (action === "add") room.tracks.push(...songs);
  else if (action === "insert") room.tracks.splice(at + 1, 0, ...songs);
  else if (action === "trim") room.tracks.splice(at + 1);
  else if (action === "shuffle") room.tracks.push(...shuffled(room.tracks.splice(at + 1)));
  else if (action === "remove") { room.tracks.splice(index, 1); if (index < at) room.currentIndex--; else if (index === at) put(at); }
  else if (action === "move") { const now = room.tracks[at]; room.tracks.splice(to, 0, ...room.tracks.splice(index, 1)); room.currentIndex = room.tracks.indexOf(now); }
  return changed();
}
const only = (what: string) => async () => { throw new Error(`${what} in the app itself. This page only has its own eight songs.`); };

export const bridge: Bridge = {
  start: async () => ({ memory, updates: null, home: house.joined ? { name: "Living Room", host: "living-room.local", localOnly: false } : null, platform: /win/i.test(navigator.platform) ? "win32" : "linux", test: null }),
  remember: async () => {}, forgetSong: async () => {}, share: async () => {}, forgetHome: async () => { house.joined = room.playing = false; house.speakers.pause(); changed(); }, lyricsFile: async () => null,
  neighbours: async (id) => shuffled(catalogue.filter((it) => it.id !== id)), lyrics: async () => null, homeSongs: async () => shared, homeSave: async () => {},
  homePlaylists: async (_, wish) => {
    const { changes, deleted } = wish as { changes: Playlist[]; deleted: string[] }, fresh = changes.map((it) => ({ ...it, tracks: it.tracks.map(own) }));
    return lists = [...lists.filter((it) => !deleted.includes(it.id) && !fresh.some((one) => one.id === it.id)), ...fresh];
  },
  import: only("Adding your own files works"), pair: only("Pairing works"), frame: async () => {}, 
  homeLook: async () => ({ homes: house.near && !house.joined ? [{ id: "living-room", name: "Living Room", open: true }] : [], mine: house.joined }),
  homeJoin: async () => {
    await new Promise((done) => setTimeout(done, 420));
    Object.assign(room, { playing: true, tracks: [online(catalogue[0]), shared[4], online(catalogue[16]), shared[6], online(catalogue[9])] });
    house.joined = true;
    lists = [];
    put(0, 21);
    return changed() as Room;
  },
  podcasts: async () => ({ shows: [], episodes: [] }), show: async () => ({ name: "", by: "", episodes: [], more: null }),
  tvFind: async () => [], tvLink: only("Playing on a TV works"), tvConnect: async () => {}, tvDo: async () => {}, onTV: () => {},
  search: async (text) => {
    await new Promise((done) => setTimeout(done, 260));
    const own = tracks.map((it, i): Video => ({ ...catalogue.find((song) => song.art === tracks[i].key)!, id: it.key, title: it.title, artist: it.artist, art: it.key }));
    return [...catalogue, ...own].filter((it) => matches(it as unknown as Track, text));
  },
  homePut: async (sent, between) => ({ room: await control(between ? "now" : "set", { tracks: sent as Track[] }) as Room }),
  control: control as Bridge["control"], homeCues: async () => ({ words: [], kind: "instrumental" }),
  homeHearts: async (wish) => {
    const { imports, changes } = wish as Wishes;
    if (imports.length) hearts = imports.map(own);
    for (const { song, liked } of changes) hearts = [...(liked ? [own(song)] : []), ...hearts.filter((it) => it.key !== song.key)];
    return { heartVersion: room.sequence, hearts, heartAliases: {} };
  },
  core, playing: () => {}, onCore: (listener) => { hear = listener; }, onCommand: () => {}, onImporting: () => {},
  updateLook: async () => null, updateFetch: async () => {}, updateInstall: async () => false, updatePage: async () => {}, onUpdate: () => {},
} satisfies Bridge;
export const files = { song: (track: Track) => `songs/${track.key}.mp3`, cover: (track: Track) => `../shots/cover-${covers[track.key]}.webp`, art: (video: Video) => `../shots/cover-${covers[video.art!]}.webp` };
