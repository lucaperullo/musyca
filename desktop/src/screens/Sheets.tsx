import { useEffect, useState } from "react";
import { app, useApp, type Sheet } from "../app";
import { Icon, type IconName } from "../icons";
import { countText, matches, online, stamp, type Playlist, type Track } from "../model";
import { Button, Cover, Empty, SearchBox, SheetFrame, Slider, Spinner } from "../parts";
import { useSearch } from "./Search";
import { Settings } from "./Settings";

const close = () => app.open(null);

function PickRow({ song, icon, off, onPick }: { song: Track; icon: IconName; off?: boolean; onPick: () => void }) {
  return <Button className="pick-row" disabled={off} onClick={onPick}><Cover track={song} size={48} radius={8} /><span className="names"><b>{song.title}</b><small>{song.artist}</small></span><i><Icon name={icon} size={20} /></i></Button>;
}

/** Songs to add somewhere: your own first, then YouTube Music. */
function Finder({ onPick, chosen, taken }: { onPick: (song: Track) => void; chosen?: Set<string>; taken?: Set<string> }) {
  const { tracks, favourites, recent } = useApp(), [query, setQuery] = useState(""), { found, busy, error, term } = useSearch(query, 240);
  const own = [...new Map([...tracks, ...favourites, ...recent].map((it) => [it.key, it])).values()].filter((it) => matches(it, term) && (app.playable(it) || it.remote));
  const songs = [...own.slice(0, 200), ...found.map(online).filter((it) => !own.some((mine) => mine.key === it.key))];
  return <>
    <SearchBox focus value={query} hint="YouTube Music or your files" onChange={setQuery} />
    {songs.map((song) => <PickRow key={song.key} song={song} off={taken?.has(song.key)} icon={taken?.has(song.key) || chosen?.has(song.key) ? "checkFilled" : "addFilled"} onPick={() => onPick(song)} />)}
    {busy && <p className="waiting"><Spinner label="Searching…" /></p>}
    {error && <p className="hint">Search unavailable. {error}</p>}
    {!songs.length && !busy && !error && <Empty icon="search" title="Find a song">Search YouTube Music, or add files in Library.</Empty>}
  </>;
}

function Editor({ list, creating }: { list: Playlist; creating?: boolean }) {
  const [draft, setDraft] = useState(list), set = (change: Partial<Playlist>) => setDraft({ ...draft, ...change });
  const move = (from: number, to: number) => { const tracks = [...draft.tracks]; tracks.splice(to, 0, ...tracks.splice(from, 1)); set({ tracks }); };
  const save = () => {
    const keys = new Set(draft.tracks.map((it) => it.key));
    if (app.savePlaylist({ ...draft, picks: draft.picks.filter((it) => keys.has(it)) })) app.open(creating && !draft.tracks.length ? { kind: "add", id: draft.id } : null);
  };
  const good = !!draft.name.trim() && draft.name.length <= 80 && draft.detail.length <= 280;
  return (
    <SheetFrame title={creating ? "New playlist" : "Edit playlist"} action={<Button className="text strong" disabled={!good} onClick={save}>{creating ? "Create" : "Save"}</Button>}>
      <form className="fields" onSubmit={(event) => { event.preventDefault(); if (good) save(); }}>
        <input autoFocus placeholder="Playlist name" aria-label="Playlist name" value={draft.name} maxLength={80} onChange={(event) => set({ name: event.target.value })} />
        <input placeholder="Description" aria-label="Description" value={draft.detail} maxLength={280} onChange={(event) => set({ detail: event.target.value })} />
      </form>
      {draft.tracks.length > 0 && <><h4>Songs</h4><div className="group">{draft.tracks.map((song, i) => (
        <div key={song.key} className="edit-row"><Button aria-label={"Remove " + song.title} className="danger" onClick={() => set({ tracks: draft.tracks.filter((it) => it.key !== song.key) })}><Icon name="minus" size={13} weight={3.4} /></Button>
          <span className="names"><b>{song.title}</b><small>{song.artist}</small></span>
          <Button aria-label="Move up" disabled={!i} onClick={() => move(i, i - 1)}><Icon name="moveUp" size={15} /></Button><Button aria-label="Move down" disabled={i === draft.tracks.length - 1} onClick={() => move(i, i + 1)}><Icon name="moveDown" size={15} /></Button></div>
      ))}</div></>}
    </SheetFrame>
  );
}

function Choose({ song }: { song: Track }) {
  const { playlists } = useApp();
  return (
    <SheetFrame title="Add to Playlist">
      <Button className="pick-row pink" onClick={() => app.open({ kind: "new", songs: [song] })}><i><Icon name="addFilled" size={22} /></i><span className="names"><b>New playlist</b></span></Button>
      {playlists.map((list) => {
        const has = list.tracks.some((it) => it.key === song.key), first = list.tracks[0];
        return <Button key={list.id} className="pick-row" disabled={has} onClick={() => { if (app.savePlaylist({ ...list, tracks: [...list.tracks, song] })) close(); }}>
          {first ? <Cover track={first} size={47} radius={7} /> : <span className="mosaic" style={{ width: 47, height: 47, borderRadius: 7 }}><Icon name="queue" size={20} /></span>}
          <span className="names"><b>{list.name}</b><small>{countText(list.tracks.length)}</small></span><i><Icon name={has ? "check" : "add"} size={18} /></i></Button>;
      })}
    </SheetFrame>
  );
}

function AddSongs({ id }: { id: string }) {
  const list = app.playlist(id), [chosen, setChosen] = useState<Track[]>([]);
  if (!list) return null;
  const keys = new Set(chosen.map((it) => it.key));
  return (
    <SheetFrame title="Add songs" action={<Button className="text strong" disabled={!chosen.length} onClick={() => { if (app.savePlaylist({ ...list, tracks: [...list.tracks, ...chosen] })) close(); }}>Add{chosen.length > 0 && ` ${chosen.length}`}</Button>}>
      <Finder chosen={keys} taken={new Set(list.tracks.map((it) => it.key))} onPick={(song) => setChosen(keys.has(song.key) ? chosen.filter((it) => it.key !== song.key) : [...chosen, song])} />
    </SheetFrame>
  );
}

function LineFinder() {
  const { lines, shift } = useApp(), [query, setQuery] = useState("");
  const found = lines.map((words) => ({ start: words[0].start, text: words.map((it) => it.text).join(" ") })).filter((it) => it.text.toLowerCase().includes(query.trim().toLowerCase()));
  return (
    <SheetFrame title="Find a line">
      <SearchBox focus value={query} hint="Search lyrics" onChange={setQuery} />
      {found.map((line, i) => <Button key={i} className="line-row" onClick={() => { app.seek(line.start - shift); close(); }}><time>{stamp(line.start)}</time><b dir="auto">{line.text}</b></Button>)}
      {!found.length && <Empty icon="search" title={`No results for “${query.trim()}”`} />}
    </SheetFrame>
  );
}

function Timer() {
  const [minutes, setMinutes] = useState(25);
  return (
    <SheetFrame title="Sleep timer" className="small">
      <p className="minutes">{minutes} min</p><Slider label="Minutes" value={(minutes - 1) / 179} onChange={(value) => setMinutes(1 + Math.round(value * 179))} />
      <Button className="pill pink full" onClick={() => { app.setSleep(Date.now() + minutes * 60_000); close(); }}>Start timer</Button>
    </SheetFrame>
  );
}

function Ask({ sheet }: { sheet: Extract<Sheet, { kind: "ask" }> }) {
  const close = () => app.open(sheet.back ?? null);
  return (
    <div className="sheet-back centre" onPointerDown={(event) => { if (event.target === event.currentTarget) close(); }}>
      <div className="alert" role="alertdialog" aria-modal aria-label={sheet.title} onKeyDown={(event) => { if (event.key === "Escape") { event.stopPropagation(); close(); } }}>
        <p>{sheet.title}</p><div><Button autoFocus onClick={close}>Cancel</Button><Button className="danger" onClick={() => { close(); sheet.run(); }}>{sheet.action}</Button></div>
      </div>
    </div>
  );
}

/** The open sheet. One that closes stays a moment longer, to leave as gently as it came. */
export function Sheets() {
  const { sheet } = useApp(), [shown, setShown] = useState(sheet);
  if (sheet && sheet !== shown) setShown(sheet);
  useEffect(() => {
    if (sheet || !shown) return;
    const timer = setTimeout(() => setShown(null), 170);
    return () => clearTimeout(timer);
  }, [sheet, shown]);
  return <div className={"sheets" + (sheet ? "" : " leaving")} inert={!sheet}><One key={shown?.kind ?? "none"} sheet={sheet ?? shown} /></div>;
}

function One({ sheet }: { sheet: Sheet | null }) {
  switch (sheet?.kind) {
    case "settings": return <Settings />;
    case "new": return <Editor creating list={{ id: crypto.randomUUID().toUpperCase(), name: "", detail: "", tracks: sheet.songs, picks: [] }} />;
    case "edit": { const list = app.playlist(sheet.id); return list ? <Editor list={list} /> : null; }
    case "choose": return <Choose song={sheet.song} />;
    case "add": return <AddSongs id={sheet.id} />;
    case "queue": return <SheetFrame title="Add to queue"><Finder onPick={(song) => { app.enqueue(song, false); close(); }} /></SheetFrame>;
    case "finder": return <LineFinder />;
    case "timer": return <Timer />;
    case "ask": return <Ask sheet={sheet} />;
    default: return null;
  }
}
