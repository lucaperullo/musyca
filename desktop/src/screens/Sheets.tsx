import { useEffect, useState } from "react";
import { app, useApp, type Sheet } from "../app";
import { Icon, type IconName } from "../icons";
import { proposal, suggest } from "../mixes";
import { countText, length, matches, online, stamp, type Playlist, type Track } from "../model";
import { Button, Cover, Empty, SearchBox, SheetFrame, Slider, Spinner } from "../parts";
import { PlaylistCover } from "./Library";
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

/** What fits, twelve at a time. The list stays calm while you pick from it: it only grows at its end. */
function useSuggestions(chosen: Track[], name: string) {
  const [state, setState] = useState<{ songs: Track[]; busy: boolean; mode: string }>({ songs: [], busy: true, mode: "" });
  const mode = chosen.length ? "songs" : name.trim().length > 2 ? "name" : "you", picked = chosen.map((it) => it.key).join();
  useEffect(() => {
    let current = true;
    setState((old) => ({ ...old, busy: true }));
    const timer = setTimeout(() => void suggest(chosen, name, app.known, app.catalogue, undefined, 24).catch(() => []).then((found) => {
      if (!current) return;
      setState((old) => {
        const taken = new Set(picked.split(",")), kept = old.mode === mode && mode === "songs" ? old.songs.filter((it) => !taken.has(it.key)).slice(0, 8) : [], keys = new Set(kept.map((it) => it.key));
        return { songs: [...kept, ...found.filter((it) => !keys.has(it.key))], busy: false, mode };
      });
    }), mode === "name" ? 500 : 0);
    return () => { current = false; clearTimeout(timer); };
  }, [picked, mode === "name" ? name.trim() : mode]);
  const taken = new Set(chosen.map((it) => it.key));
  return { ...state, songs: state.songs.filter((it) => !taken.has(it.key)).slice(0, 12) };
}

/** A new playlist, with songs that fit from the first moment. */
function Maker({ songs: first }: { songs: Track[] }) {
  const [name, setName] = useState(""), [detail, setDetail] = useState(""), [songs, setSongs] = useState(first), [query, setQuery] = useState("");
  const { songs: ideas, busy } = useSuggestions(songs, name), { found, busy: searching, term } = useSearch(query, 240), { tracks, favourites } = useApp();
  const title = proposal(songs), keys = new Set(songs.map((it) => it.key)), good = name.length <= 80 && detail.length <= 280;
  const own = [...new Map([...tracks, ...favourites].map((it) => [it.key, it])).values()].filter((it) => matches(it, term)).slice(0, 40);
  const shown = term ? [...own, ...found.map(online).filter((it) => !own.some((mine) => mine.key === it.key))] : ideas;
  const add = (more: Track[]) => setSongs([...songs, ...more.filter((it) => !keys.has(it.key))]);
  const save = () => {
    const id = crypto.randomUUID().toUpperCase(), called = name.trim() || title;
    if (!app.savePlaylist({ id, name: called, detail: detail.trim(), tracks: songs, picks: [] })) return;
    close();
    app.show({ title: called, detail: songs.length ? `New playlist with ${countText(songs.length)}` : "New playlist", icon: "check", action: "Open", run: () => app.go("library", { kind: "playlist", id }) });
  };
  return (
    <SheetFrame className="maker" title="New playlist" action={<Button className="text strong" disabled={!good} onClick={save}>Create</Button>}>
      <section className="making">
        <div className="maker-head"><PlaylistCover list={{ tracks: songs }} size={104} radius={18} />
          <form className="fields" onSubmit={(event) => { event.preventDefault(); if (good) save(); }}>
            <input autoFocus placeholder={title} aria-label="Playlist name" value={name} maxLength={80} onChange={(event) => setName(event.target.value)} />
            <input placeholder="Description" aria-label="Description" value={detail} maxLength={280} onChange={(event) => setDetail(event.target.value)} />
          </form></div>
        <h4>{songs.length ? `${countText(songs.length)} · ${length(songs)}` : "Songs"}</h4>
        {songs.length ? <div className="group">{songs.map((song) => <div key={song.key} className="edit-row"><Button aria-label={"Remove " + song.title} className="danger" onClick={() => setSongs(songs.filter((it) => it.key !== song.key))}><Icon name="minus" size={13} weight={3.4} /></Button><span className="names"><b>{song.title}</b><small>{song.artist}</small></span></div>)}</div>
          : <p className="note">Pick a song, and more that fit appear beside it.</p>}
      </section>
      <section className="ideas">
        <SearchBox value={query} hint="Find a song" onChange={setQuery} />
        <div className="heading"><h4>{term ? "Found" : "Suggestions"}</h4>{!term && songs.length > 0 && ideas.length > 1 && <Button className="text" onClick={() => add(ideas.slice(0, 10))}><Icon name="sparkles" size={14} />Add {Math.min(10, ideas.length)} that fit</Button>}</div>
        {shown.map((song) => <PickRow key={song.key} song={song} off={keys.has(song.key)} icon={keys.has(song.key) ? "checkFilled" : "addFilled"} onPick={() => add([song])} />)}
        {!shown.length && (busy || searching ? <p className="waiting"><Spinner label="Finding songs…" /></p> : <p className="note">{term ? `No results for “${term}”` : songs.length ? "Nothing more that fits right now." : "Type a name or a mood, like Rainy Sunday."}</p>)}
      </section>
    </SheetFrame>
  );
}

function Editor({ list }: { list: Playlist }) {
  const [draft, setDraft] = useState(list), set = (change: Partial<Playlist>) => setDraft({ ...draft, ...change });
  const move = (from: number, to: number) => { const tracks = [...draft.tracks]; tracks.splice(to, 0, ...tracks.splice(from, 1)); set({ tracks }); };
  const save = () => {
    const keys = new Set(draft.tracks.map((it) => it.key));
    if (app.savePlaylist({ ...draft, picks: draft.picks.filter((it) => keys.has(it)) })) app.open(null);
  };
  const good = !!draft.name.trim() && draft.name.length <= 80 && draft.detail.length <= 280;
  return (
    <SheetFrame title="Edit playlist" action={<Button className="text strong" disabled={!good} onClick={save}>Save</Button>}>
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
/** Asked once, before this computer belongs to that home. */
function HomeCode({ sheet: { home, fault, back } }: { sheet: Extract<Sheet, { kind: "code" }> }) {
  const { joining } = useApp(), [code, setCode] = useState(""), close = () => app.open(back ?? null), title = `${home.name} asks for its code`;
  return (
    <div className="sheet-back centre" onPointerDown={(event) => { if (event.target === event.currentTarget) close(); }}>
      <form className="alert asks" role="dialog" aria-modal aria-label={title} onKeyDown={(event) => { if (event.key === "Escape") { event.stopPropagation(); close(); } }}
        onSubmit={(event) => { event.preventDefault(); if (code.trim() && !joining) void app.join(home, code); }}>
        <p>{title}</p>
        <small className={fault ? "wrong" : ""} role={fault ? "alert" : undefined}>{fault ?? "Only this once. Whoever set up this home knows it."}</small>
        <input autoFocus placeholder="Code" aria-label="Code" autoComplete="off" spellCheck={false} maxLength={64} value={code} onChange={(event) => setCode(event.target.value)} />
        <div><Button type="button" onClick={close}>Cancel</Button><Button type="submit" disabled={!code.trim() || !!joining}>{joining ? "Joining…" : "Join"}</Button></div>
      </form>
    </div>
  );
}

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
    case "settings": return <Settings at={sheet.at} />;
    case "new": return <Maker songs={sheet.songs} />;
    case "edit": { const list = app.playlist(sheet.id); return list ? <Editor list={list} /> : null; }
    case "choose": return <Choose song={sheet.song} />;
    case "add": return <AddSongs id={sheet.id} />;
    case "queue": return <SheetFrame title="Add to queue"><Finder onPick={(song) => { app.enqueue(song, false); close(); }} /></SheetFrame>;
    case "finder": return <LineFinder />;
    case "timer": return <Timer />;
    case "ask": return <Ask sheet={sheet} />;
    case "code": return <HomeCode sheet={sheet} />;
    default: return null;
  }
}
