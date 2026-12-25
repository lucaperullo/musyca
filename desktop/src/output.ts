import { seconds, type Track, type Video } from "./model";

/** After that many seconds of silence here, a choice made by hand counts no more. */
const patience = 1800;

/** Where newly picked music plays. The home's speakers are the first choice, unless there is a reason to stay here.
 * The same rules as in the phone apps.
 * `here`: this computer is the output. `byHand`: somebody chose it, rather than a home that came by.
 * `silent`: for how long nothing was heard here. */
export const goesHome = (it: { here: boolean; online: boolean; homePlays: boolean; playsHere: boolean; byHand: boolean; silent: number }) =>
  it.online && (!it.here || (!it.homePlays && !(it.byHand && (it.playsHere || it.silent < patience))));

// ---- The online version of a song that is only on this computer

/** Another recording, even under the same name */
const versions = new Set(["live", "remix", "acoustic", "instrumental", "karaoke", "cover", "slowed", "sped", "nightcore", "demo", "edit"]);
const fillers = new Set(["feat", "ft", "featuring", "with", "the", "a", "and", "e", "official", "video", "audio", "prod", "by"]);

const words = (text: string) => new Set(text.normalize("NFD").replace(/\p{M}/gu, "").toLowerCase().replace(/['’]/g, "").split(/[^\p{L}\p{N}]+/u).filter(Boolean));
/** The title without what stands in brackets or after "feat." */
function core(title: string) {
  const found = new Set([...words(title.replace(/\s*[([].*?[)\]]|\s+(feat|ft)\.?\s.*$/gi, ""))].filter((it) => !fillers.has(it)));
  return found.size ? found : words(title);
}
const by = (song: Track) => (song.artist === "Unknown artist" ? "" : song.artist);
const within = (part: Set<string>, all: Set<string>) => [...part].every((it) => all.has(it));

export const standInQuery = (song: Track) => `${song.title} ${by(song)}`.trim();

/** The first result that is this recording: title, artist and length have to agree. */
export function standIn(song: Track, results: Video[]): Video | undefined {
  const mine = words(`${song.title} ${by(song)}`), kind = (title: string) => [...words(title)].filter((it) => versions.has(it)).sort().join();
  return results.find((video) => {
    const theirs = words(`${video.title} ${video.artist}`), long = seconds(video.length);
    if (!within(core(song.title), theirs) || !within(core(video.title), mine) || kind(song.title) !== kind(video.title)) return false;
    const known = [...words(video.artist)].some((it) => !fillers.has(it) && mine.has(it));
    if (!known && by(song)) return false;
    return song.seconds > 0 && long > 0 ? Math.abs(song.seconds - long) <= (known ? 12 : 3) : known;
  });
}
