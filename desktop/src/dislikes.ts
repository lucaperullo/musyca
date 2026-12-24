import { normal, system, type Track } from "./model";

/** What you don't want to hear, and how much. The rules are the phone apps'. One dislike takes the song away and
 * makes similar ones rarer. More of them, for songs of one artist or of one kind, take that artist or kind away.
 * Songs skipped early count a little, and what you like and listen to counts against it. It stays on this computer. */
export type Entry = {
  key: string; title: string; artist: string;
  /** What YouTube plays after it: songs and artists of its kind */
  kin: string[]; kinArtists: string[];
};
type Skip = { key: string; by: string; at: number };
type State = { songs: Entry[]; skips: Skip[]; artists: Record<string, string> };
type Song = Pick<Track, "key" | "title" | "artist">;

/** From this weight on, a song is never suggested. */
const NEVER = 2;
const SONGS = 400, SKIPS = 300, KIN = 25, DAY = 86_400;
const who = (artist: string) => { const by = normal(artist); return by === "unknownartist" ? "" : by; };
const print = ({ title, artist }: { title: string; artist: string }) => normal(title) + "|" + normal(artist);

const empty = (): State => ({ songs: [], skips: [], artists: {} });
let state = empty();
/** How much each artist is liked, from favourites, plays and playlists */
let love = new Map<string, number>();
/** The same as `state.songs`, ready to be compared, and what was worked out for each song */
let ready: { by: string; kin: Set<string>; kinArtists: Set<string> }[] = [], keys = new Set<string>(), names = new Set<string>();
const verdicts = new Map<string, boolean>();

function change(next: Partial<State>, keep = true) {
  state = { ...state, ...next };
  state = { ...state, songs: state.songs.slice(0, SONGS), skips: state.skips.slice(0, SKIPS) };
  ready = state.songs.map((it) => ({ by: who(it.artist), kin: new Set(it.kin), kinArtists: new Set(it.kinArtists) }));
  keys = new Set(state.songs.map((it) => it.key));
  names = new Set(state.songs.map(print));
  verdicts.clear();
  if (keep) void system.remember("dislikes", state);
}

export const dislikes = {
  recall(saved: unknown) { change({ ...empty(), ...(saved as State | undefined) }, false); },
  get songs() { return state.songs; },
  get artists() { return Object.values(state.artists).sort((a, b) => a.localeCompare(b)); },
  get empty() { return !state.songs.length && !Object.keys(state.artists).length; },
  has: (key: string) => keys.has(key),
  /** Whether this artist has a name and could be turned off. */
  named: (artist: string) => !!who(artist) && !Object.hasOwn(state.artists, who(artist)),

  add({ key, title, artist }: Song) {
    change({ songs: [{ key, title, artist, kin: [], kinArtists: [] }, ...state.songs.filter((it) => it.key !== key)], skips: state.skips.filter((it) => it.key !== key) });
  },
  remove(key: string) { if (keys.has(key)) change({ songs: state.songs.filter((it) => it.key !== key) }); },
  /** The songs that YouTube finds similar to a disliked one */
  learn(key: string, similar: Song[]) {
    change({ songs: state.songs.map((it) => {
      if (it.key !== key) return it;
      const near = similar.slice(0, KIN);
      return { ...it, kin: near.map((song) => song.key), kinArtists: [...new Set(near.map((song) => who(song.artist)))].filter((by) => by && by !== who(it.artist)) };
    }) });
  },
  off(artist: string) { if (who(artist)) change({ artists: { ...state.artists, [who(artist)]: artist } }); },
  on(artist: string) { const { [who(artist)]: _, ...artists } = state.artists; change({ artists }); },
  skipped({ key, artist }: Song, at = Math.floor(Date.now() / 1000)) { change({ skips: [{ key, by: who(artist), at }, ...state.skips] }); },
  loving(liked: Map<string, number>) { love = liked; verdicts.clear(); },

  /** How unwelcome a song is: 0 is fine, `NEVER` and more is not suggested at all. `at` in seconds. */
  weight(song: Song, at = Date.now() / 1000) {
    if (!state.songs.length && !state.skips.length && dislikes.empty) return 0;
    const by = who(song.artist);
    if (Object.hasOwn(state.artists, by) || keys.has(song.key) || names.has(print(song))) return Infinity;
    let sum = 0;
    for (const it of ready) {
      if (by && it.by === by) sum += 1;
      else if (it.kin.has(song.key)) sum += 0.7;
      else if (it.kinArtists.has(by)) sum += 0.5;
    }
    // A month later a skip counts half. Skips alone make an artist rarer, but don't take it away.
    const passed = state.skips.filter((it) => it.key === song.key || (by && it.by === by))
      .reduce((all, it) => all + (it.key === song.key ? 0.5 : 0.2) * 0.5 ** (Math.max(0, at - it.at) / DAY / 30), 0);
    sum += Math.min(1.2, passed);
    return sum > 0 ? Math.max(0, sum - Math.min(2.5, 0.3 * (love.get(by) ?? 0))) : 0;
  },
  never(song: Song) {
    const known = verdicts.get(song.key) ?? dislikes.weight(song) >= NEVER;
    verdicts.set(song.key, known);
    return known;
  },
  /** Whether nothing by this artist is suggested any more */
  gone: (artist: string) => dislikes.weight({ key: "", title: "", artist }) >= NEVER,
};
