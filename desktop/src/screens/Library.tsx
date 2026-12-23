import { useState } from "react";
import { app, useApp } from "../app";
import { Icon } from "../icons";
import { countText, length, matches, type Playlist, type Track } from "../model";
import { Button, contextMenu, Cover, Empty, GlassIcon, MenuButton, PlayActions, Row, SearchBox, songActions, Spinner, Title, Wash, type Item } from "../parts";

const start = (song: Track, songs: Track[]) => void app.play(song, songs);

function PlaylistCover({ list, size, radius = 13 }: { list: Playlist; size: number; radius?: number }) {
  const [first] = list.tracks;
  return (
    <span className="mosaic" style={{ width: size, height: size, borderRadius: radius }}>
      {list.tracks.length > 3 ? list.tracks.slice(0, 4).map((track) => <Cover key={track.key} track={track} radius={0} />)
        : first ? <Cover track={first} radius={radius} className="whole" /> : <Icon name="queue" size={size * 0.42} />}
    </span>
  );
}
const playlistMenu = (list: Playlist) => (): Item[] => [
  { label: "Add songs", icon: "add", run: () => app.open({ kind: "add", id: list.id }) },
  { label: "Edit playlist", icon: "edit", run: () => app.open({ kind: "edit", id: list.id }) }, "line",
  { label: "Delete playlist", icon: "bin", danger: true, run: () => app.open({ kind: "ask", title: "Delete this playlist? Your music files will stay in the library.", action: "Delete playlist", run: () => app.deletePlaylist(list.id) }) },
];

/** What the home server is playing. */
function HomeCard() {
  const { room, home, shared, current, roomBusy } = useApp(), count = room?.queue?.length ?? 0;
  return (
    <div className="home-card">
      <i><Icon name="wave" size={21} /></i>
      <span className="names">
        <b>{shared ? current!.title : home!.name}</b>
        <small>{count ? `${home!.name} · ${room!.loading ? "Loading" : room!.playing ? "Playing" : "Paused"} · ${count} in queue` : "Shared queue · Add songs"}</small>
      </span>
      {count > 0 && <Button disabled={roomBusy} aria-label={room!.playing ? "Pause at home" : "Play at home"} onClick={() => void app.control(room!.playing ? "stop" : "start")}><Icon name={room!.playing ? "pause" : "play"} size={15} /></Button>}
      <Button aria-label="Home server settings" onClick={() => app.open({ kind: "settings" })}><Icon name="sliders" size={16} /></Button>
    </div>
  );
}

function Output() {
  const { online, useHome, home, route, device } = useApp();
  const label = useHome ? home!.name : home && !online ? `This ${device} · ${home.name} is away` : `This ${device}`;
  return (
    <MenuButton className="output" aria-label="Where music plays" items={() => home ? [
      { label: "Automatic", checked: route === "automatic", run: () => app.select("automatic") },
      { label: home.name, checked: route === "home", run: () => app.select("home") },
      { label: `This ${device}`, checked: route === "here", run: () => app.select("here") },
    ] : [{ label: `This ${device}`, checked: true }, "line", { label: "Pair a home server…", icon: "speakers", run: () => app.open({ kind: "settings" }) }]}>
      <i className={online || !home ? "on" : ""} />{label}<Icon name="down" size={12} weight={3} />
    </MenuButton>
  );
}

function Songs() {
  const { tracks, playlists, busy, online, home, device } = useApp();
  const [filter, setFilter] = useState<"all" | "saved" | "home">("all"), [query, setQuery] = useState<string | null>(null);
  const list = tracks.filter((it) => matches(it, query ?? "") && (filter === "all" || (filter === "saved" ? it.saved : it.remote)));
  const menu = (song: Track) => (): Item[] => [
    ...songActions(song), "line",
    !song.saved && { label: `Save on this ${device}`, icon: "download", run: () => void app.saveHere(song) },
    song.saved && { label: `Remove from this ${device}`, icon: "bin", danger: true, run: () => app.forget(song) },
  ];
  return <>
    <Title actions={<>
      <GlassIcon icon="addPlaylist" label="New playlist" onClick={() => app.open({ kind: "new", songs: [] })} />
      <GlassIcon icon="settings" label="Settings" onClick={() => app.open({ kind: "settings" })} />
      <GlassIcon icon="add" glyph={22} label="Add Music" selected disabled={!!busy} onClick={() => void app.import()} />
    </>}>Library</Title>
    <Output />
    {online && <HomeCard />}
    {busy && <p className="busy"><Spinner label={busy} /></p>}
    {query === null && playlists.length > 0 && <section className="shelf">
      <div className="heading">
        <Button className="more-of" onClick={() => app.go("library", { kind: "playlists" })}>Playlists<Icon name="forward" size={14} weight={3} /></Button>
        <Button className="text" aria-label="New playlist" onClick={() => app.open({ kind: "new", songs: [] })}><Icon name="add" size={13} weight={2.8} />New</Button>
      </div>
      <div className="strip">
        {playlists.map((list) => (
          <Button key={list.id} className="card" onClick={() => app.go("library", { kind: "playlist", id: list.id })} onContextMenu={contextMenu(playlistMenu(list))}>
            <PlaylistCover list={list} size={148} /><b>{list.name}</b><small>{countText(list.tracks.length)} · {length(list.tracks)}</small>
          </Button>
        ))}
      </div>
    </section>}
    {!tracks.length ? (
      <Empty icon="queue" title={home ? "Home library" : "Your music, in one place"} action={<Button className="pill pink" disabled={!!busy} onClick={() => void app.import()}>Add Music</Button>}>
        Add audio files to keep a copy in Musyca, or find a song in Search.
      </Empty>
    ) : <>
      <div className="songs-head">
        {list.length > 0 && query === null && <PlayActions songs={list} start={start} />}
        <span className={query === null ? "" : "finding"}>{query === null ? countText(list.length, "track") : "Find a song"}</span>
        <Button className="icon" aria-label={query === null ? "Find a song" : "Close search"} onClick={() => setQuery(query === null ? "" : null)}><Icon name={query === null ? "search" : "closeFilled"} size={query === null ? 16 : 18} weight={2.5} /></Button>
        <MenuButton className={"icon" + (filter === "all" ? "" : " pink")} aria-label="Filter songs" items={() => [
          { label: "All songs", checked: filter === "all", run: () => setFilter("all") },
          { label: `On this ${device}`, checked: filter === "saved", run: () => setFilter("saved") },
          { label: home?.name ?? "Home server", checked: filter === "home", disabled: !home, run: () => setFilter("home") },
        ]}><Icon name="filter" size={17} weight={2.4} /></MenuButton>
      </div>
      {query !== null && <SearchBox focus value={query} hint="Find in Library" onChange={setQuery} />}
      {list.length ? <div className="rows">{list.map((song) => <Row key={song.key} song={song} menu={menu(song)} onPlay={() => (app.current?.key === song.key ? app.expand(true) : void app.play(song, list, false))} />)}</div>
        : query?.trim() ? <Empty icon="search" title={`No results for “${query.trim()}”`}>Check the spelling or try a new search.</Empty> : <Empty icon="queue" title="No songs here">Choose All songs to see your full library.</Empty>}
    </>}
  </>;
}

const Back = ({ children }: { children: string }) => <Button className="back" onClick={() => app.go("library")}><Icon name="back" size={18} weight={2.6} />{children}</Button>;

function Playlists() {
  const { playlists } = useApp(), [query, setQuery] = useState("");
  const found = playlists.filter((it) => it.name.toLowerCase().includes(query.trim().toLowerCase()));
  return <>
    <Back>Library</Back>
    <Title actions={<GlassIcon icon="add" label="New playlist" onClick={() => app.open({ kind: "new", songs: [] })} />}>Playlists</Title>
    <SearchBox value={query} hint="Find a playlist" onChange={setQuery} />
    {found.map((list) => (
      <Button key={list.id} className="playlist-row" onClick={() => app.go("library", { kind: "playlist", id: list.id })} onContextMenu={contextMenu(playlistMenu(list))}>
        <PlaylistCover list={list} size={64} radius={9} /><span className="names"><b>{list.name}</b><small>{countText(list.tracks.length)} · {length(list.tracks)}</small></span><Icon name="forward" size={14} />
      </Button>
    ))}
  </>;
}

function PlaylistPage({ list }: { list: Playlist }) {
  const { online } = useApp(), items = app.resolved(list.tracks), picks = items.filter((it) => list.picks.includes(it.key));
  const remove = (song: Track) => app.savePlaylist({ ...list, tracks: list.tracks.filter((it) => it.key !== song.key), picks: list.picks.filter((it) => it !== song.key) });
  return <>
    <div className="heading"><Back>Library</Back><span className="tools">
      <GlassIcon size={38} glyph={17} icon="add" label="Add songs" onClick={() => app.open({ kind: "add", id: list.id })} />
      <MenuButton className="round" aria-label="Playlist options" items={playlistMenu(list)}><Icon name="more" size={17} /></MenuButton></span></div>
    <div className="playlist-head">
      <PlaylistCover list={list} size={184} radius={20} />
      <h1>{list.name}</h1>
      {list.detail && <p>{list.detail}</p>}
      <small>{countText(list.tracks.length)} · {length(list.tracks)}</small>
    </div>
    {items.length > 0 && <PlayActions songs={items} start={start} />}
    {online && items.length > 0 && items.length <= 100 && <Button className="text wide" onClick={() => void app.addToRoom(items)}><Icon name="speakers" size={15} />Add playlist to home queue</Button>}
    {picks.length > 0 && <div className="heading small"><span><Icon name="sparkles" size={13} /> {picks.length === 1 ? "1 discovery" : `${picks.length} discoveries`}</span><Button className="text" onClick={() => start(picks[0], picks)}>Play discoveries</Button></div>}
    <div className="rows">{items.map((song) => <Row key={song.key} song={song} onPlay={() => start(song, items)} trailing={list.picks.includes(song.key) && <span className="pick" title="Discovery"><Icon name="sparkles" size={13} /></span>}
      menu={() => [...songActions(song), "line", { label: "Remove from Playlist", icon: "minus", danger: true, run: () => remove(song) }]} />)}</div>
    <Button className="text wide" onClick={() => app.open({ kind: "add", id: list.id })}><Icon name="addFilled" size={18} />Add songs</Button>
  </>;
}

export function Library() {
  const { place, tracks, current } = useApp(), list = place.kind === "playlist" ? app.playlist(place.id) : undefined;
  return (
    <div className="page" key={place.kind + (list?.id ?? "")}>
      <Wash track={list ? list.tracks[0] : current ?? tracks[0]} />
      <div className="scroll">{list ? <PlaylistPage list={list} /> : place.kind === "playlists" ? <Playlists /> : <Songs />}</div>
    </div>
  );
}
