import { useState, type DragEvent, type ReactNode } from "react";
import { app, useApp } from "../app";
import { Icon } from "../icons";
import { countText, type Track } from "../model";
import { Button, carried, contextMenu, MenuButton } from "../parts";
import { mixMenu, PlaylistCover, playlistMenu, theirMenu } from "./Library";
import { outputs } from "./Player";

/** Takes a song that is dropped here. */
function Drop({ take, className = "", children, ...rest }: { take?: (song: Track) => void; className?: string; children: ReactNode } & Partial<Parameters<typeof Button>[0]>) {
  const [over, setOver] = useState(false), mine = (event: DragEvent) => !!take && event.dataTransfer.types.includes(carried);
  return (
    <Button {...rest} className={className + (over ? " over" : "")} onDragOver={(event: DragEvent) => { if (mine(event)) { event.preventDefault(); event.dataTransfer.dropEffect = "copy"; setOver(true); } }} onDragLeave={() => setOver(false)}
      onDrop={(event: DragEvent) => { setOver(false); if (mine(event)) { event.preventDefault(); take!(JSON.parse(event.dataTransfer.getData(carried)) as Track); } }}>{children}</Button>
  );
}

/** Your music, always at hand where there is room for it: playlists, what was made for you, and where it plays. */
export function Side() {
  const { playlists, housemates, made: mixes, tab, place, tv, home, homes, joining, atHome, shared, device, fetching } = useApp();
  const at = (kind: string, id: string) => tab === "library" && place.kind === kind && "id" in place && place.id === id;
  const where = tv ? tv.name : atHome ? home!.name : `This ${device}`;
  return (
    <aside className="side-pane" aria-label="Your music">
      <div className="scroll">
        <div className="heading"><Button className="more-of" onClick={() => app.go("library", { kind: "playlists" })}>Playlists</Button>
          <Drop className="icon" aria-label="New playlist" title="New playlist" take={(song) => app.open({ kind: "new", songs: [song] })} onClick={() => app.open({ kind: "new", songs: [] })}><Icon name="add" size={17} weight={2.4} /></Drop></div>
        {playlists.map((list) => (
          <Drop key={list.id} className="shelf-row" aria-current={at("playlist", list.id) || undefined} take={(song) => app.addTo(list.id, [song])} onClick={() => app.go("library", { kind: "playlist", id: list.id })} onContextMenu={contextMenu(playlistMenu(list))}>
            <PlaylistCover list={list} size={38} radius={8} /><span className="names"><b>{list.name}</b><small>{countText(list.tracks.length)}</small></span></Drop>
        ))}
        {!playlists.length && <p className="note">Your playlists stay here. Drop a song on + to start one.</p>}
        {mixes.length > 0 && <><div className="heading"><h2>Made for you</h2></div>
          {mixes.map((mix) => (
            <Button key={mix.id} className="shelf-row" aria-current={at("mix", mix.id) || undefined} onClick={() => app.go("library", { kind: "mix", id: mix.id })} onContextMenu={contextMenu(mixMenu(mix))}>
              <PlaylistCover list={mix} size={38} radius={8} /><span className="names"><b>{mix.name}</b><small>{countText(mix.tracks.length)}</small></span></Button>
          ))}</>}
        {housemates.map((mate, i) => <section key={mate.name + i}><div className="heading"><h2>From {mate.name}</h2></div>
          {[...mate.lists, ...mate.mixes].map((list) => (
            <Button key={list.id} className="shelf-row" aria-current={at("shared", list.id) || undefined} onClick={() => app.go("library", { kind: "shared", id: list.id })} onContextMenu={contextMenu(theirMenu(list))}>
              <PlaylistCover list={list} size={38} radius={8} /><span className="names"><b>{list.name}</b><small>{countText(list.tracks.length)}</small></span></Button>
          ))}</section>)}
      </div>
      <div className="plays-on">
        <MenuButton className="shelf-row" aria-label="Where music plays" items={outputs}>
          <i className={atHome || tv ? "on" : ""}><Icon name={tv ? "tv" : atHome ? "speakers" : "computer"} size={18} /></i><span className="names"><small>Plays on</small><b>{where}</b></span><Icon name="updown" size={14} /></MenuButton>
        {shared && <Button className="pill slim" disabled={fetching} onClick={() => app.select("here")}>{fetching ? "Fetching…" : "Play here"}</Button>}
        {!home && homes.map((it) => <Button key={it.id} className="pill slim pink" disabled={!!joining} onClick={() => void app.join(it)}><Icon name="speakers" size={14} />{joining === it.id ? "Joining…" : `Join ${it.name}`}</Button>)}
      </div>
    </aside>
  );
}
