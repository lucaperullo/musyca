// The YouTube Music catalogue as a guest, and timed lyrics from LRCLIB.
// Adapted from YMusicV4 engine/scripts/source/src/logic/yt/{ytmusic,musicCommands,musicParse}.ts.
"use strict";

const VERSION = "1.20260707.12.00";
const ORIGIN = "https://music.youtube.com";
const AGENT = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36";
const VIDEO = /^[A-Za-z0-9_-]{11}$/;

/** The language and country to ask in, then what to fall back to. The catalogue refuses the whole
 * question when it doesn't know one of them, as with "zh-Hans-CN", "es-419" or the "C" of a bare Linux. */
function places(locale) {
  let known = {};
  try { known = new Intl.Locale(locale); } catch { /* not a language */ }
  const language = known.language ?? "en", country = /^[A-Z]{2}$/.test(known.region ?? "") ? known.region : "US";
  return [[language, country], [language, "US"], ["en", "US"]].filter(([hl, gl], i, all) => i === all.findIndex((it) => it[0] === hl && it[1] === gl));
}

async function catalog(path, fields, locale) {
  let answer;
  for (const place of places(locale)) {
    answer = await ask(path, fields, place);
    if (answer.status !== 400) break;
  }
  if (!answer.ok) throw new Error("Music catalogue unavailable.");
  return answer.json();
}

function ask(path, fields, [hl, gl]) {
  return fetch(`${ORIGIN}/youtubei/v1/${path}?prettyPrint=false`, {
    method: "POST",
    credentials: "omit",
    signal: AbortSignal.timeout(15_000),
    headers: {
      "Content-Type": "application/json", Origin: ORIGIN, "User-Agent": AGENT,
      "X-Youtube-Client-Name": "67", "X-Youtube-Client-Version": VERSION,
    },
    body: JSON.stringify({
      ...fields,
      context: { client: { clientName: "WEB_REMIX", clientVersion: VERSION, platform: "DESKTOP", hl, gl } },
    }),
  });
}

/** Every renderer called `name` in the answer, in order. */
function* rows(node, name) {
  if (Array.isArray(node)) for (const item of node) yield* rows(item, name);
  else if (node && typeof node === "object") {
    if (node[name]) yield node[name];
    else for (const value of Object.values(node)) yield* rows(value, name);
  }
}

const picture = (thumbnail) => thumbnail?.thumbnails?.at(-1)?.url;

async function search(text, locale) {
  const root = await catalog("search", { query: text, params: "EgWKAQIIAWoKEAkQBRAKEAMQBA%3D%3D" }, locale);
  const found = new Map();
  for (const row of rows(root, "musicResponsiveListItemRenderer")) {
    const id = row.playlistItemData?.videoId, columns = row.flexColumns ?? [];
    if (!VIDEO.test(id ?? "") || found.has(id) || columns.length < 2) continue;
    const runs = (index) =>
      (columns[index].musicResponsiveListItemFlexColumnRenderer?.text?.runs ?? []).map((run) => run.text).filter(Boolean);
    const [title] = runs(0), meta = runs(1);
    if (!title) continue;
    found.set(id, {
      id, title, artist: meta[0] ?? "YouTube Music",
      art: picture(row.thumbnail?.musicThumbnailRenderer?.thumbnail),
      length: meta.at(-1)?.includes(":") ? meta.at(-1) : "",
    });
  }
  return [...found.values()];
}

async function neighbours(id, locale) {
  if (!VIDEO.test(id)) return [];
  const root = await catalog("next", { videoId: id, playlistId: "RDAMVM" + id, isAudioOnly: true }, locale);
  const found = new Map();
  const text = (field) => field?.runs?.[0]?.text ?? field?.simpleText;
  for (const row of rows(root, "playlistPanelVideoRenderer")) {
    const title = text(row.title), artist = text(row.shortBylineText), length = text(row.lengthText);
    if (!VIDEO.test(row.videoId ?? "") || row.videoId === id || found.has(row.videoId) || !title || !artist || !length) continue;
    found.set(row.videoId, { id: row.videoId, title, artist, length, art: picture(row.thumbnail) });
  }
  return [...found.values()];
}

/** The best timed lyrics for a song, as LRC text, or null. */
async function lyrics({ title, artist, seconds }) {
  const ask = async (query) => {
    const answer = await fetch("https://lrclib.net/api/search?" + new URLSearchParams(query), {
      signal: AbortSignal.timeout(8_000), headers: { "User-Agent": "Musyca/1.0" },
    });
    if (!answer.ok) throw new Error("Lyrics are unavailable right now.");
    return (await answer.json()).filter((item) => item.syncedLyrics);
  };
  let matches = await ask({ track_name: title, artist_name: artist });
  if (!matches.length) {
    const name = title.split(/[([]/)[0].trim() || title;
    matches = (await ask({ q: `${name} ${artist}` }))
      .filter((item) => item.trackName?.toLowerCase().includes(name.toLowerCase()));
  }
  const distance = (item) => (seconds > 0 && item.duration ? Math.abs(item.duration - seconds) : 0);
  const best = matches.sort((a, b) => distance(a) - distance(b))[0];
  if (!best || distance(best) >= Math.max(12, seconds * 0.05)) return null;
  return { lrc: best.syncedLyrics, duration: best.duration ?? seconds };
}

module.exports = { search, neighbours, lyrics };
