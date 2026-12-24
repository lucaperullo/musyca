import { dislikes } from "./dislikes";
import { normal, online, seconds, system, type Track, type Video } from "./model";

/** Discover, as on the phones: radio stations of the songs you love, ranked by a small model that learns
 * only from what happens on this computer. */
export type Suggestion = { track: Track; source: Video; fresh: boolean; votes: number };

export const why = ({ votes, fresh, source }: Suggestion) =>
  votes > 1 ? `Matched ${votes} of your picks · ${source.title}`
    : `${fresh ? "New artist · " : "Similar to "}${source.title} · ${source.artist}`;

type State = { weights: Record<string, number>; recent: string[]; seeds: string[]; context: Record<string, string[]> };
const fresh = (): State => ({ weights: {}, recent: [], seeds: [], context: {} });
let state = fresh();
const store = () => void system.remember("taste", state);

export const taste = {
  recall(saved: unknown) { state = { ...fresh(), ...(saved as State | undefined) }; },
  reset() { state = fresh(); store(); },
  prediction: (fields: string[]) => 1 / (1 + Math.exp(-fields.reduce((sum, field) => sum + (state.weights[field] ?? 0), 0))),
  learn(song: Track, signal: "like" | "more" | "skip" | "hide" | "finish") {
    if (song.video?.podcast) return;
    const context = state.context[song.key];
    if (!context && (signal === "skip" || signal === "finish")) return;
    const fields = context ?? ["artist:" + normal(song.artist)];
    const strength = { more: 1, hide: 1, like: 0.82, skip: 0.39, finish: 0.34 }[signal];
    const delta = ((signal === "skip" || signal === "hide" ? 0 : 1) - taste.prediction(fields)) * strength;
    state.weights = Object.fromEntries(
      Object.entries(state.weights).map(([key, value]) => [key, value * 0.991] as const).filter(([, value]) => Math.abs(value) > 0.015));
    fields.forEach((field, i) => {
      const next = (state.weights[field] ?? 0) + delta * [0.8, 0.64, 0.44, 0.18][i];
      state.weights[field] = Math.max(-2.2, Math.min(2.2, next));
    });
    store();
  },
  seedScore(song: Video) {
    const artist = normal(song.artist), weight = (key: string) => state.weights[key] ?? 0;
    return 0.45 * (weight("artist:" + artist) + weight("source:" + artist)) + weight("seed:" + song.id) - (state.seeds.includes(song.id) ? 1.1 : 0);
  },
  utility(song: Video, seed: Video, isNew: boolean, rank: number, votes: number) {
    return 2.2 * taste.prediction(features(song, seed, isNew)) + 1.3 / (1 + 0.12 * rank) + Math.log(votes) * 0.54
      + (isNew ? 0.15 : 0) - (state.recent.includes("yt-" + song.id) ? 1.6 : 0) - 1.3 * Math.min(3, dislikes.weight(online(song)));
  },
  presented(picks: Suggestion[], sources: Video[]) {
    for (const pick of picks) state.context[pick.track.key] = features(pick.track.video!, pick.source, pick.fresh);
    const keys = picks.map((pick) => pick.track.key), seeds = sources.map((seed) => seed.id);
    state.recent = [...keys, ...state.recent.filter((key) => !keys.includes(key))].slice(0, 120);
    state.seeds = [...seeds, ...state.seeds.filter((id) => !seeds.includes(id))].slice(0, 18);
    state.context = Object.fromEntries(Object.entries(state.context).filter(([key]) => state.recent.includes(key)));
    store();
  },
};

const features = (song: Video, seed: Video, isNew: boolean) =>
  ["artist:" + normal(song.artist), "seed:" + seed.id, "source:" + normal(seed.artist), isNew ? "new" : "familiar"];

/** Up to six songs, each by another artist, whose radio starts the mix. */
export function anchors(hearts: Video[], groups: Video[][], focus?: Video | null): Video[] {
  const pool = [...new Map([...hearts, ...groups.flat()].filter((song) => !song.podcast).map((song) => [song.id, song])).values()];
  const scored = pool.map((song) => [song, taste.seedScore(song) + Math.random()] as const).sort((a, b) => b[1] - a[1]).map(([song]) => song);
  const artists = new Set<string>(), chosen: Video[] = [];
  const add = (song?: Video | null) => {
    if (!song || chosen.length > 5 || artists.has(normal(song.artist))) return;
    artists.add(normal(song.artist));
    chosen.push(song);
  };
  add(focus);
  if (hearts.length && groups.length) {
    const liked = new Set(hearts.map((song) => song.id));
    add(scored.find((song) => liked.has(song.id)));
    add(scored.find((song) => !liked.has(song.id)));
  }
  scored.forEach(add);
  return chosen;
}

/** Later pages mix songs already suggested into the seeds. */
export function continuation(base: Video[], prior: Suggestion[], unwelcome: (song: Track) => boolean, used: Set<string>): Video[] {
  if (!prior.length) return base;
  const links = prior.slice(-60).filter((pick) => !unwelcome(pick.track) && !used.has(pick.track.video!.id)).map((pick) => pick.track.video!)
    .map((song) => [song, taste.seedScore(song) + Math.random() * 0.6] as const).sort((a, b) => b[1] - a[1]).map(([song]) => song);
  const artists = new Set<string>();
  return [...base.slice(0, 3), ...links, ...base.slice(3)].filter((song) => {
    const name = normal(song.artist);
    return !artists.has(name) && artists.add(name);
  }).slice(0, 6);
}

export type Station = [Video, Video[]];
export async function stations(seeds: Video[]): Promise<Station[]> {
  const found = await Promise.all(seeds.map(async (seed): Promise<Station> => [seed, await system.neighbours(seed.id).catch(() => [])]));
  return found.filter(([, songs]) => songs.length);
}

export function rank(found: Station[], options: {
  known: Track[]; hidden: Set<string>; newOnly: boolean; previous: Set<string>; focus?: string; history: Suggestion[];
}): Suggestion[] {
  const { known, hidden, newOnly, previous, focus, history } = options;
  const print = (title: string, artist: string) => normal(title) + "|" + normal(artist);
  const excluded = new Set([...known.map((it) => it.key), ...hidden, ...found.map(([seed]) => "yt-" + seed.id), ...history.map((it) => it.track.key)]);
  const titles = new Set([...known, ...history.map((it) => it.track)].map((it) => print(it.title, it.artist)));
  const recent = new Set(history.slice(-6).map((it) => normal(it.track.artist)));
  const familiar = new Set(known.map((it) => normal(it.artist)));
  const groups = new Map<string, [Video, Video, number][]>();
  for (const [seed, songs] of found) {
    const seen = new Set<string>();
    songs.forEach((song, place) => {
      const artist = normal(song.artist), long = seconds(song.length);
      if (seen.has(song.id) || !artist || long < 40 || long >= 1200 || excluded.has("yt-" + song.id) || recent.has(artist)
        || titles.has(print(song.title, song.artist)) || (newOnly && familiar.has(artist)) || dislikes.never(online(song))) return;
      seen.add(song.id);
      groups.set(song.id, [...(groups.get(song.id) ?? []), [song, seed, place]]);
    });
  }
  const scored = [...groups.values()].map((matches) => matches.map(([song, seed, place]) => {
    const isNew = !familiar.has(normal(song.artist));
    const value = taste.utility(song, seed, isNew, place, matches.length) - (previous.has("yt-" + song.id) ? 1 : 0) + (seed.id === focus ? 1.45 : 0);
    return { pick: { track: online(song), source: seed, fresh: isNew, votes: matches.length }, value };
  }).reduce((best, one) => (one.value > best.value ? one : best)));
  const chosen: Suggestion[] = [], sources = new Map<string, number>();
  let left = scored;
  while (left.length && chosen.length < 30) {
    // Every third place goes to an artist you do not know yet.
    const explore = chosen.length % 3 === 2 && left.some((it) => it.pick.fresh);
    const priority = (it: (typeof left)[number]) =>
      it.value - (sources.get(it.pick.source.id) ?? 0) * 0.28 - (explore && !it.pick.fresh ? 10 : 0);
    const { pick } = left.reduce((best, one) => (priority(one) > priority(best) ? one : best));
    const mark = print(pick.track.title, pick.track.artist);
    if (titles.has(mark)) { left = left.filter((it) => it.pick !== pick); continue; }
    titles.add(mark);
    chosen.push(pick);
    sources.set(pick.source.id, (sources.get(pick.source.id) ?? 0) + 1);
    left = left.filter((it) => normal(it.pick.track.artist) !== normal(pick.track.artist));
  }
  return chosen;
}
