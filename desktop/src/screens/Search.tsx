import { useEffect, useState } from "react";
import { app, useApp } from "../app";
import { online, reason, system, type Track, type Video } from "../model";
import { Button, Empty, Row, SearchBox, songActions, Spinner, Title, Wash } from "../parts";

/** Songs from YouTube Music as you type. */
export function useSearch(text: string, wait = 360) {
  const [state, setState] = useState<{ found: Video[]; busy: boolean; error: string | null }>({ found: [], busy: false, error: null }), [attempt, setAttempt] = useState(0);
  const term = text.trim();
  useEffect(() => {
    if (!term) { setState({ found: [], busy: false, error: null }); return; }
    let current = true;
    setState((old) => ({ ...old, busy: true, error: null }));
    const timer = setTimeout(async () => {
      try {
        const found = await system.search(term);
        if (current) setState({ found, busy: false, error: null });
      } catch (error) { if (current) setState({ found: [], busy: false, error: reason(error) }); }
    }, attempt ? 0 : wait);
    return () => { current = false; clearTimeout(timer); };
  }, [term, attempt, wait]);
  return { ...state, term, again: () => setAttempt((it) => it + 1) };
}

let kept = "";
export function Search() {
  const { recent } = useApp(), [query, setQuery] = useState(kept), { found, busy, error, term, again } = useSearch(query);
  useEffect(() => { kept = query; }, [query]);
  const songs: Track[] = term ? found.map(online) : recent.filter((it) => it.video);
  return (
    <div className="page">
      <Wash track={recent[0]} />
      <div className="scroll">
        <Title actions={busy && <Spinner />}>Search</Title>
        <SearchBox focus value={query} hint="Songs or artists on YouTube Music" onChange={setQuery} onSubmit={again} />
        {songs.length ? <>
          <h2 className="over">{term ? "YouTube Music" : "Recently Played"}</h2>
          <div className="rows">{songs.map((song) => <Row key={song.key} song={song} menu={() => songActions(song)} onPlay={() => (app.current?.key === song.key ? app.expand(true) : void app.play(song, songs))} />)}</div>
        </> : busy ? <div className="bones" aria-hidden>{[0, 1, 2, 3, 4].map((i) => <div key={i}><i /><span><b /><small /></span></div>)}</div>
          : error ? <Empty icon="alert" title="Search unavailable" action={<Button className="pill" onClick={again}>Try Again</Button>}>{error}</Empty>
            : term ? <Empty icon="search" title={`No results for “${term}”`}>Check the spelling or try a new search.</Empty>
              : <Empty icon="play" title="YouTube Music">Find a song or artist to start listening.</Empty>}
      </div>
    </div>
  );
}
