import { useState } from "react";
import { app, useApp } from "../app";
import { Icon } from "../icons";
import { countText, length, stamp, type Track } from "../model";
import { Button, contextMenu, Cover, dislikeActions, GlassIcon, MenuButton, songActions, type Item } from "../parts";

/** How much of what comes next is already on the server's disk. */
function Readiness({ next }: { next: Track[] }) {
  const { room } = useApp(), ready = next.map((it) => !it.video || !!room?.saved?.includes(it.video.id) || !!room?.buffered?.includes(it.video.id)), count = ready.filter(Boolean).length;
  return (
    <p className="readiness" title="Songs on disk can play without a live stream.">
      <span>{ready.map((it, i) => <i key={i} className={it ? "on" : ""} />)}</span>
      {count === ready.length ? (count === 1 ? "Next song ready" : `Next ${count} songs ready`) : `${count} of ${ready.length} ready`}
    </p>
  );
}

export function Queue() {
  const { queue, position, shared, tv } = useApp(), [history, setHistory] = useState(false);
  const upcoming = queue.map((_, i) => i).filter((i) => i > position), earlier = queue.map((_, i) => i).filter((i) => i < position).reverse();
  const list = history ? earlier : upcoming, songs = list.map((i) => queue[i]);
  const actions = (i: number) => (): Item[] => [
    i > position + 1 && { label: "Play Next", icon: "next", run: () => app.move(i, position + 1) },
    i > position + 1 && { label: "Move Up", icon: "moveUp", run: () => app.move(i, i - 1) },
    i > position && i + 1 < queue.length && { label: "Move Down", icon: "moveDown", run: () => app.move(i, i + 1) },
    ...songActions(queue[i]).filter((it) => it && it !== "line" && (it.label === "Add to Playlist" || it.label.startsWith("Open"))),
    ...dislikeActions(queue[i]),
    i > position && "line", i > position && { label: "Remove from Queue", icon: "minus", danger: true, run: () => app.remove(i) },
  ];
  return (
    <div className="queue">
      <div className="scroll">
        <header>
          <div><h2>{history ? "History" : "Up Next"}</h2><p><Icon name={tv ? "tv" : shared ? "speakers" : "computer"} size={13} />{countText(list.length)}{songs.some((it) => it.seconds >= 60) && `\u2002·\u2002${length(songs)}`}</p></div>
          {history ? <GlassIcon size={36} glyph={17} icon="back" label="Up Next" onClick={() => setHistory(false)} /> : <>
            <GlassIcon size={36} glyph={18} icon="add" label="Add songs" onClick={() => app.open({ kind: "queue" })} />
            <MenuButton className="round" aria-label="Queue options" items={() => [
              { label: "History", icon: "clock", disabled: !earlier.length, run: () => setHistory(true) },
              { label: "Shuffle Upcoming", icon: "shuffle", disabled: upcoming.length < 2, run: () => app.shuffleUpcoming() }, "line",
              { label: "Clear Upcoming", icon: "bin", danger: true, disabled: !upcoming.length, run: () => app.open({ kind: "ask", title: "Clear upcoming songs? The current song will keep playing.", action: "Clear Upcoming", run: () => app.clearUpcoming() }) },
            ]}><Icon name="more" size={17} /></MenuButton>
          </>}
        </header>
        {shared && !history && upcoming.length > 0 && <Readiness next={upcoming.slice(0, 3).map((i) => queue[i])} />}
        {list.length ? list.map((i, n) => (
          <div key={queue[i].key + i} className={n ? "item" : "item first"} onContextMenu={contextMenu(actions(i))}>
            <Button className="song" onClick={() => void app.jump(i)}>
              <Cover track={queue[i]} size={n ? 44 : 52} radius={n ? 10 : 12} /><span className="names"><b>{queue[i].title}</b><small>{queue[i].artist}</small></span>
            </Button>
            {queue[i].seconds > 0 && <time>{stamp(queue[i].seconds)}</time>}
            <MenuButton className="icon more" aria-label={"Options for " + queue[i].title} items={actions(i)}><Icon name="more" size={17} /></MenuButton>
          </div>
        )) : <div className="empty"><Icon name="queue" size={32} /><h3>{history ? "No earlier songs" : "You’re all caught up"}</h3>{!history && <Button className="pill" onClick={() => app.open({ kind: "queue" })}>Add songs</Button>}</div>}
      </div>
    </div>
  );
}
