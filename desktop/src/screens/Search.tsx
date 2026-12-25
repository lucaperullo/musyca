import { useEffect, useState } from "react";
import { app, useApp } from "../app";
import { Icon } from "../icons";
import { online, reason, system, type Episodes, type Show, type Track, type Video } from "../model";
import { Button, Cover, Empty, GlassIcon, PlayActions, Row, SearchBox, songActions, Spinner, Title, Wash } from "../parts";

/** What `ask` finds as you type. */
function useLookup<T>(text: string, ask: (term: string) => Promise<T>, nothing: T, wait: number) {
  const [state, setState] = useState<{ found: T; busy: boolean; error: string | null }>({ found: nothing, busy: false, error: null }), [attempt, setAttempt] = useState(0);
  const term = text.trim();
  useEffect(() => {
    if (!term) { setState({ found: nothing, busy: false, error: null }); return; }
    let current = true;
    setState((old) => ({ ...old, busy: true, error: null }));
    const timer = setTimeout(async () => {
      try {
        const found = await ask(term);
        if (current) setState({ found, busy: false, error: null });
      } catch (error) { if (current) setState({ found: nothing, busy: false, error: reason(error) }); }
    }, attempt ? 0 : wait);
    return () => { current = false; clearTimeout(timer); };
  }, [term, attempt, wait]);
  return { ...state, term, again: () => setAttempt((it) => it + 1) };
}

const noSongs: Video[] = [], nothing = { shows: [] as Show[], episodes: noSongs };
/** Songs from YouTube Music as you type. */
export const useSearch = (text: string, wait = 360) => useLookup(text, system.search, noSongs, wait);

/** A show's picture, drawn like a song's. */
const sleeve = (show: { id: string; name: string; by: string; art?: string }): Track =>
  ({ key: show.id, title: show.name, artist: show.by, ext: "stream", seconds: 0, video: { id: show.id, title: show.name, artist: show.by, art: show.art, length: "" } });
const Bones = () => <div className="bones" aria-hidden>{[0, 1, 2, 3, 4].map((i) => <div key={i}><i /><span><b /><small /></span></div>)}</div>;
const Rows = ({ songs }: { songs: Track[] }) => <div className="rows">{songs.map((song) => <Row key={song.key} song={song} menu={() => songActions(song)} onPlay={() => (app.current?.key === song.key ? app.expand(true) : void app.play(song, songs, true, null, true))} />)}</div>;

function Podcasts({ query, open }: { query: string; open: (show: Show) => void }) {
  const { recent } = useApp(), { found, busy, error, term, again } = useLookup(query, system.podcasts, nothing, 360), heard = recent.filter((it) => it.video?.podcast);
  if (!term) return heard.length ? <><h2 className="over">Recently Played</h2><Rows songs={heard} /></> : <Empty icon="mic" title="Podcasts">Find a show or an episode to start listening.</Empty>;
  if (!found.shows.length && !found.episodes.length) return busy ? <Bones />
    : error ? <Empty icon="alert" title="Search unavailable" action={<Button className="pill" onClick={again}>Try Again</Button>}>{error}</Empty>
      : <Empty icon="search" title={`No results for “${term}”`}>Check the spelling or try a new search.</Empty>;
  return <>
    {found.shows.length > 0 && <><h2 className="over">Shows</h2><div className="rows">{found.shows.slice(0, 6).map((show) => (
      <div className="row" key={show.id}><div className="line"><Button className="song" onClick={() => open(show)}><span className="sleeve"><Cover track={sleeve(show)} size={42} /></span><span className="names"><b>{show.name}</b><small>{show.by}</small></span><Icon name="forward" size={17} /></Button></div></div>
    ))}</div></>}
    {found.episodes.length > 0 && <><h2 className="over">Episodes</h2><Rows songs={found.episodes.map(online)} /></>}
  </>;
}

function ShowPage({ show, back }: { show: Show; back: () => void }) {
  const [page, setPage] = useState<Episodes | null>(null), [busy, setBusy] = useState(false), [error, setError] = useState<string | null>(null);
  const load = async () => {
    setBusy(true);
    setError(null);
    try {
      const next = await system.show(show.id, page?.more);
      setPage((old) => (old ? { ...old, more: next.more, episodes: [...old.episodes, ...next.episodes.filter((it) => !old.episodes.some((has) => has.id === it.id)).map((it) => ({ ...it, artist: old.name }))] } : next));
    } catch (fault) { setError(reason(fault)); }
    setBusy(false);
  };
  useEffect(() => { void load(); }, []);
  const songs = page?.episodes.map(online) ?? [], dates = new Map(page?.episodes.map((it) => ["yt-" + it.id, it.date])), face = sleeve({ ...show, art: page?.art ?? show.art });
  return (
    <div className="page">
      <Wash track={face} />
      <div className="scroll">
        <header className="title"><GlassIcon icon="back" label="Back" onClick={back} /></header>
        <div className="show"><Cover track={face} size={132} radius={18} large /><span className="names"><h1>{show.name}</h1><small>{page?.by || show.by}</small></span></div>
        {songs.length > 0 && <PlayActions songs={songs} start={(song, from) => void app.play(song, from)} />}
        <div className="rows">{songs.map((song) => <Row key={song.key} song={song} menu={() => songActions(song)} note={dates.get(song.key) && <p className="why">{dates.get(song.key)}</p>} onPlay={() => (app.current?.key === song.key ? app.expand(true) : void app.play(song, songs))} />)}</div>
        {busy && !songs.length ? <Bones /> : <div className="foot">{error && <p>{error}</p>}
          {busy ? <Spinner label="Loading…" /> : (page?.more || error) && <Button className="pill full" onClick={() => void load()}><Icon name="refresh" size={15} weight={2.4} />{error ? "Try again" : "Load more"}</Button>}</div>}
      </div>
    </div>
  );
}

let kept = "", kind: "songs" | "podcasts" = "songs", opened: Show | null = null;
export function Search() {
  const { recent, settings } = useApp(), [query, setQuery] = useState(kept), [mode, setMode] = useState(kind), [show, setShow] = useState(opened);
  const podcasts = settings.podcasts && mode === "podcasts", { found, busy, error, term, again } = useSearch(podcasts ? "" : query);
  useEffect(() => { kept = query; kind = mode; opened = show; }, [query, mode, show]);
  if (settings.podcasts && show) return <ShowPage key={show.id} show={show} back={() => setShow(null)} />;
  const songs: Track[] = term ? found.map(online) : recent.filter((it) => it.video && !it.video.podcast);
  return (
    <div className="page">
      <Wash track={recent[0]} />
      <div className="scroll">
        <Title actions={busy && <Spinner />}>Search</Title>
        <SearchBox focus value={query} hint={podcasts ? "Shows or episodes on YouTube Music" : "Songs or artists on YouTube Music"} onChange={setQuery} onSubmit={again} />
        {settings.podcasts && <div className="chips" role="tablist">{([["songs", "Songs"], ["podcasts", "Podcasts"]] as const).map(([id, name]) => <Button key={id} role="tab" aria-selected={id === mode} onClick={() => setMode(id)}>{name}</Button>)}</div>}
        {podcasts ? <Podcasts query={query} open={setShow} /> : songs.length ? <>
          <h2 className="over">{term ? "YouTube Music" : "Recently Played"}</h2>
          <Rows songs={songs} />
        </> : busy ? <Bones />
          : error ? <Empty icon="alert" title="Search unavailable" action={<Button className="pill" onClick={again}>Try Again</Button>}>{error}</Empty>
            : term ? <Empty icon="search" title={`No results for “${term}”`}>Check the spelling or try a new search.</Empty>
              : <Empty icon="play" title="YouTube Music">Find a song or artist to start listening.</Empty>}
      </div>
    </div>
  );
}
