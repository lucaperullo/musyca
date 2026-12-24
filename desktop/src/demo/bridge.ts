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
const only = (what: string) => async () => { throw new Error(`${what} in the app itself. This page only has its own eight songs.`); };

export const bridge: Bridge = {
  start: async () => ({ memory, home: null, platform: /win/i.test(navigator.platform) ? "win32" : "linux", test: null }),
  remember: async () => {}, forgetSong: async () => {}, share: async () => {}, forgetHome: async () => {}, lyricsFile: async () => null,
  neighbours: async (id) => shuffled(catalogue.filter((it) => it.id !== id)), lyrics: async () => null, homeSongs: async () => [], homeSave: async () => {}, homePlaylists: async () => [],
  import: only("Adding your own files works"), pair: only("Pairing works"), frame: async () => {}, homeLook: async () => ({ homes: [], mine: false }), homeJoin: only("Joining a home works"),
  podcasts: async () => ({ shows: [], episodes: [] }), show: async () => ({ name: "", by: "", episodes: [], more: null }),
  tvFind: async () => [], tvLink: only("Playing on a TV works"), tvConnect: async () => {}, tvDo: async () => {}, onTV: () => {},
  search: async (text) => {
    await new Promise((done) => setTimeout(done, 260));
    const own = tracks.map((it, i): Video => ({ ...catalogue.find((song) => song.art === tracks[i].key)!, id: it.key, title: it.title, artist: it.artist, art: it.key }));
    return [...catalogue, ...own].filter((it) => matches(it as unknown as Track, text));
  },
  control: async () => { throw new Error("No home server."); }, homeCues: async () => ({ words: [], kind: "" }), homeHearts: async () => ({ heartVersion: 0, hearts: [] }),
  core, playing: () => {}, onCore: (listener) => { hear = listener; }, onCommand: () => {}, onImporting: () => {},
} satisfies Bridge & { control: () => Promise<Room> };
export const files = { song: (track: Track) => `songs/${track.key}.mp3`, cover: (track: Track) => `../shots/cover-${covers[track.key]}.webp`, art: (video: Video) => `../shots/cover-${covers[video.art!]}.webp` };
