import { useState } from "react";
import { app, useApp } from "../app";
import { Icon } from "../icons";
import { countText, matches, type Track } from "../model";
import { Button, Cover, Empty, GlassIcon, MenuButton, PlayActions, Row, SearchBox, songActions, Title, Wash } from "../parts";

const open = (song: Track, songs: Track[]) => (app.current?.key === song.key ? app.expand(true) : void app.play(song, songs));

/** The last three songs you loved, fanned out. */
function Fan({ songs }: { songs: Track[] }) {
  return (
    <div className="fan" aria-hidden>
      {songs.length ? songs.slice(0, 3).map((song, i) => {
        const angle = [0, -13, 13][i];
        return <span key={song.key} style={{ zIndex: 3 - i, transform: `translate(${angle * 4.2}px, ${i ? 7 : 0}px) rotate(${angle}deg)` }}><Cover track={song} size={124} radius={14} /></span>;
      }) : <i><Icon name="heartFilled" size={60} /></i>}
    </div>
  );
}

export function Favourites() {
  const { favourites, device, home } = useApp();
  const [query, setQuery] = useState<string | null>(null), [here, setHere] = useState(false), [byTitle, setByTitle] = useState(false);
  const list = app.resolved(favourites).filter((it) => (!here || it.saved) && matches(it, query ?? ""));
  if (byTitle) list.sort((a, b) => a.title.localeCompare(b.title, undefined, { numeric: true }));
  return (
    <div className="page">
      <Wash track={favourites[0]} />
      <div className="scroll">
        <Title actions={favourites.length > 0 && <>
          <GlassIcon icon={query === null ? "search" : "close"} label={query === null ? "Search favourites" : "Close search"} onClick={() => setQuery(query === null ? "" : null)} />
          <MenuButton className="round big" aria-label="Sort" items={() => [
            { label: "Recently added", checked: !byTitle, run: () => setByTitle(false) }, { label: "Song title", checked: byTitle, run: () => setByTitle(true) },
          ]}><Icon name="sort" size={19} weight={2.2} /></MenuButton>
        </>}>Favourites</Title>
        {!favourites.length ? <div className="loved">
          <Fan songs={[]} /><h2>Save the songs you love</h2><p>Click the heart on a song to find it here.</p>
          <Button className="pill pink" onClick={() => app.go("search")}><Icon name="search" size={16} weight={2.4} />Search YouTube Music</Button>
        </div> : <>
          {query === null ? <><Fan songs={favourites} />{list.length > 0 && <PlayActions songs={list} start={open} />}</> : <SearchBox focus value={query} hint="Find a favourite" onChange={setQuery} />}
          <div className="heading small count"><b>{countText(list.length)}</b>
            {(home || favourites.some((it) => !it.video)) && <Button className={"text quiet" + (here ? " pink" : "")} aria-pressed={here} onClick={() => setHere(!here)}><Icon name={here ? "checkFilled" : "download"} size={15} />On this {device}</Button>}
          </div>
          {list.length ? <div className="rows">{list.map((song) => <Row key={song.key} song={song} onPlay={() => open(song, list)} menu={() => songActions(song)} />)}</div>
            : query?.trim() ? <Empty icon="search" title={`No results for “${query.trim()}”`}>Check the spelling or try a new search.</Empty> : <Empty icon="download" title="No saved audio">This filter shows songs you can play offline.</Empty>}
        </>}
      </div>
    </div>
  );
}
