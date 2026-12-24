import { dislikes } from "./dislikes";
import { rank, taste, type Station } from "./discover";
import { matches, normal, online, seconds, shuffled, type Playlist, type Track, type Video } from "./model";

/** Playlists made from what you like. The rules are the same in every Musyca, and everything but the
 * questions for songs that fit stays on this computer. */
export type Play = { key: string; at: number; done: boolean; song?: Track };
export type Mix = { id: string; name: string; why: string; made: number; tracks: Track[] };
export type Known = { tracks: Track[]; favourites: Track[]; playlists: Playlist[]; plays: Play[]; hidden: Set<string>; now?: Date };
export type Catalogue = { radio(id: string): Promise<Video[]>; find(text: string): Promise<Video[]> };

const DAY = 86_400, MOST = 25;
const print = (song: { title: string; artist: string }) => normal(song.title) + "|" + normal(song.artist);
const music = (song: Track) => !song.video?.podcast && (!song.seconds || (song.seconds >= 40 && song.seconds < 1200));

/** How fond you are of each song and artist. */
export function fondness({ tracks, favourites, playlists, plays, hidden, now = new Date() }: Known) {
  const songs = new Map<string, Track>(), points = new Map<string, number>(), heard = new Map<string, Play[]>(), at = now.getTime() / 1000;
  const listed = playlists.flatMap((list) => list.tracks);
  for (const song of [...tracks, ...favourites, ...listed, ...plays.flatMap((it) => it.song ?? [])]) if (!songs.has(song.key) && !hidden.has(song.key) && music(song)) songs.set(song.key, song);
  const add = (key: string, value: number) => { if (songs.has(key)) points.set(key, (points.get(key) ?? 0) + value); };
  for (const { key } of favourites) add(key, 3);
  for (const key of new Set(listed.map((it) => it.key))) add(key, 0.7);
  for (const play of plays) {
    if (!songs.has(play.key)) continue;
    heard.set(play.key, [...(heard.get(play.key) ?? []), play]);
    add(play.key, (play.done ? 1.2 : 0.6) * Math.exp(-(at - play.at) / DAY / 21));
  }
  const value = (song: Track) => points.get(song.key) ?? 0;
  const loved = [...points.keys()].map((key) => songs.get(key)!).sort((a, b) => value(b) - value(a));
  const artists = new Map<string, { name: string; points: number; songs: Track[] }>();
  for (const song of loved) {
    const id = normal(song.artist);
    if (!id) continue;
    const one = artists.get(id) ?? { name: song.artist, points: 0, songs: [] };
    one.points += Math.min(4, value(song));
    one.songs.push(song);
    artists.set(id, one);
  }
  return { songs, value, loved, heard, at, artists: [...artists].sort(([, a], [, b]) => b.points - a.points) };
}

const parts = [["mornings", 5], ["afternoons", 11], ["evenings", 17], ["nights", 23]] as const;
export const partOf = (when: Date) => parts.findLast(([, from]) => when.getHours() >= from)?.[0] ?? "nights";

/** One you know, then two new ones, and nobody twice in a row while there is a choice. */
function weave(known: Track[], fresh: Track[], most = MOST): Track[] {
  const left = [[...known], [...fresh]], mix: Track[] = [];
  while (mix.length < most && (left[0].length || left[1].length)) {
    const last = normal(mix.at(-1)?.artist ?? ""), other = (list: Track[]) => list.findIndex((it) => normal(it.artist) !== last);
    const order = mix.length % 3 ? [left[1], left[0]] : left, list = order.find((it) => other(it) >= 0) ?? order.find((it) => it.length)!;
    mix.push(...list.splice(Math.max(0, other(list)), 1));
  }
  return mix;
}

/** The songs of some stations, best first. `share` is how many one artist may have. */
function ranked(found: Station[], skip: (song: Track) => boolean, share: (artist: string) => number, familiar: Set<string>, avoid: Set<string>, most: number): Track[] {
  const groups = new Map<string, { song: Video; seed: Video; place: number }[]>();
  for (const [seed, songs] of found) songs.forEach((song, place) => {
    const long = seconds(song.length);
    if (long >= 40 && long < 1200 && normal(song.artist) && !dislikes.never(online(song)) && !skip(online(song))) groups.set(song.id, [...(groups.get(song.id) ?? []), { song, seed, place }]);
  });
  const scored = [...groups.values()].map((votes) => ({
    song: online(votes[0].song),
    value: Math.max(...votes.map(({ song, seed, place }) => taste.utility(song, seed, !familiar.has(normal(song.artist)), place, votes.length))) - (avoid.has("yt-" + votes[0].song.id) ? 2 : 0),
  })).sort((a, b) => b.value - a.value);
  const count = new Map<string, number>(), titles = new Set<string>(), chosen: Track[] = [];
  for (const { song } of scored) {
    const artist = normal(song.artist), used = count.get(artist) ?? 0;
    if (chosen.length >= most || used >= share(artist) || titles.has(print(song))) continue;
    count.set(artist, used + 1);
    titles.add(print(song));
    chosen.push(song);
  }
  return chosen;
}

/** Asks for each station once, three at a time. */
function radios({ radio, find }: Catalogue) {
  const asked = new Map<string, Promise<Station | null>>(), turns: Promise<unknown>[] = [Promise.resolve(), Promise.resolve(), Promise.resolve()];
  let next = 0, reached = false;
  const ask = (song: Track) => {
    const known = asked.get(song.key);
    if (known) return known;
    const lane = next++ % 3, answer = turns[lane].then(async (): Promise<Station | null> => {
      try {
        const seed = song.video ?? (await find(`${song.title} ${song.artist}`))[0], songs = seed ? await radio(seed.id) : [];
        reached = true;
        return songs.length ? [seed, songs] : null;
      } catch { return null; }
    });
    turns[lane] = answer;
    asked.set(song.key, answer);
    return answer;
  };
  return { of: async (songs: Track[]) => (await Promise.all(songs.map(ask))).flatMap((it) => (it ? [it] : [])), get reached() { return reached; } };
}

/** All mixes, or only one of them again with other songs. */
export async function makeMixes(known: Known, catalogue: Catalogue, only?: Mix): Promise<{ mixes: Mix[]; reached: boolean }> {
  const { songs, value, loved, heard, at, artists } = fondness(known), stations = radios(catalogue), made = Math.floor(at);
  const mixes: Mix[] = [], avoid = new Set(only?.tracks.map((it) => it.key)), wants = (id: string) => !only || only.id === id;
  const add = (id: string, name: string, why: string, tracks: Track[], least = 12) => { if (tracks.length >= least) mixes.push({ id, name, why, made, tracks }); };
  const titles = new Set([...songs.values()].map(print)), familiar = new Set([...songs.values()].map((it) => normal(it.artist)));
  const skip = (song: Track) => known.hidden.has(song.key) || songs.has(song.key) || titles.has(print(song));

  if (wants("repeat")) {
    const often = [...heard].map(([key, plays]) => ({ song: songs.get(key)!, plays: plays.filter((it) => at - it.at < 30 * DAY) }))
      .filter((it) => it.plays.length > 1).sort((a, b) => b.plays.length - a.plays.length || b.plays[0].at - a.plays[0].at);
    add("repeat", "On repeat", "What you play most right now", often.slice(0, 30).map((it) => it.song), 8);
  }

  const favourites = artists.filter(([id, it]) => (only ? wants("artist:" + id) : it.points >= 3)).slice(0, 3);
  await Promise.all(favourites.map(async ([id, artist], place) => {
    const found = await stations.of(artist.songs.slice(0, 2)), near = new Set(found.flatMap(([, list]) => list.flatMap((it) => ["yt-" + it.id, print(it)])));
    const fits = loved.filter((it) => normal(it.artist) !== id && (near.has(it.key) || near.has(print(it))));
    // A third of it you know already, and the artist has five songs in all.
    const own = [...artist.songs.slice(0, Math.max(2, 5 - Math.min(3, fits.length))), ...fits], old = own.slice(0, 8), mine = old.filter((it) => normal(it.artist) === id).length;
    const tracks = weave(old, ranked(found, skip, (it) => (it === id ? 5 - mine : 2), familiar, avoid, MOST - old.length));
    if (tracks.length >= 12 && found.length) mixes.push({ id: "artist:" + id, name: `${artist.name} and more`, why: `Because you like ${artist.name}`, made: made + place / 10, tracks });
  }));
  mixes.sort((a, b) => (a.id === "repeat" ? -1 : b.id === "repeat" ? 1 : a.made - b.made)).forEach((it) => { it.made = made; });

  if (wants("new") && loved.length) {
    const seeds = new Map<string, Track>(), taken = new Set(favourites.map(([id]) => id));
    for (const song of loved.map((it) => [it, value(it) + Math.random() * 2 - (taken.has(normal(it.artist)) ? 3 : 0)] as const).sort((a, b) => b[1] - a[1]).map(([it]) => it))
      if (seeds.size < 4 && !seeds.has(normal(song.artist))) seeds.set(normal(song.artist), song);
    const found = await stations.of([...seeds.values()]);
    const picks = rank(found, { known: [...songs.values()], hidden: known.hidden, newOnly: true, previous: avoid, history: [] }).slice(0, MOST);
    add("new", "New for you", "Artists you don’t know yet", picks.map((it) => it.track));
    if (picks.length > 11) taste.presented(picks, found.map(([seed]) => seed));
  }

  if (wants("back")) {
    const hearts = new Set(known.favourites.map((it) => it.key));
    const missed = [...songs.values()].filter((it) => { const plays = heard.get(it.key); return plays && (hearts.has(it.key) || plays.length > 2) && at - plays[0].at > 45 * DAY; });
    add("back", "Back to these", "You liked these and haven’t heard them lately", shuffled(missed).sort((a, b) => Number(hearts.has(b.key)) - Number(hearts.has(a.key))).slice(0, MOST), 8);
  }

  const part = partOf(new Date(at * 1000));
  if (wants("day")) {
    const then = [...heard].map(([key, plays]) => ({ song: songs.get(key)!, all: plays.length, now: plays.filter((it) => partOf(new Date(it.at * 1000)) === part).length }))
      .filter((it) => it.now > 1 && it.now * 2 >= it.all).sort((a, b) => b.now - a.now).map((it) => it.song);
    if (then.length > 7) {
      const found = then.length < MOST ? await stations.of(then.slice(0, 2)) : [];
      add("day", "Your " + part, "What you play at this time", weave(then.slice(0, MOST), ranked(found, skip, () => 2, familiar, avoid, MOST - then.length)));
    }
  }
  return { mixes, reached: stations.reached };
}

// ---- Help with a new playlist

const kept = new Map<string, Promise<Video[]>>();
/** Stations are asked for again and again while songs are picked. */
function radio(id: string, ask: Catalogue["radio"]) {
  const known = kept.get(id) ?? ask(id);
  kept.delete(id);
  kept.set(id, known);
  known.catch(() => kept.delete(id));
  if (kept.size > 60) kept.delete(kept.keys().next().value!);
  return known;
}

/** Songs that go with the chosen ones, with the name, or with you. */
export async function suggest(chosen: Track[], name: string, known: Known, { radio: ask, find }: Catalogue, seeds = chosen.slice(-3), most = 12): Promise<Track[]> {
  const taken = new Set([...chosen.map((it) => it.key), ...known.hidden]), titles = new Set(chosen.map(print));
  const free = (song: Track) => !taken.has(song.key) && !titles.has(print(song)) && music(song);
  const { loved, songs } = fondness(known);
  if (seeds.length) {
    const found = await radios({ radio: (id) => radio(id, ask), find }).of(seeds), own = new Map([...songs.values()].map((it) => [print(it), it]));
    // The library's own copy of a song is better than the one from YouTube.
    return ranked(found, (it) => !free(it), () => 2, new Set([...songs.values()].map((it) => normal(it.artist))), new Set(), most).map((it) => own.get(print(it)) ?? it);
  }
  const text = name.trim();
  if (text.length > 2) {
    const mine = [...songs.values()].filter((it) => matches(it, text) && free(it)).slice(0, 6), marks = new Set(mine.map(print));
    return [...mine, ...(await find(text)).map(online).filter((it) => free(it) && !marks.has(print(it)))].slice(0, most);
  }
  return loved.filter(free).slice(0, most);
}

/** A name for a playlist nobody has named yet. */
export function proposal(chosen: Track[], now = new Date()): string {
  const artists = new Map<string, { name: string; count: number }>();
  for (const { artist } of chosen) { const id = normal(artist); if (id) artists.set(id, { name: artist, count: (artists.get(id)?.count ?? 0) + 1 }); }
  const [first] = [...artists.values()].sort((a, b) => b.count - a.count);
  if (!first) return { mornings: "Morning mix", afternoons: "Afternoon mix", evenings: "Evening mix", nights: "Night mix" }[partOf(now)];
  return (artists.size === 1 ? first.name : `${first.name} and more`).slice(0, 80);
}
