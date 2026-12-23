import { useEffect, useRef, useState } from "react";
import { createRoot } from "react-dom/client";
import "@fontsource-variable/inter";
import "@fontsource/open-runde/latin-600.css";
import "@fontsource/open-runde/latin-700.css";
import "../style.css";
import { app, useApp } from "../app";
import { files } from "../model";
import { Opening } from "../opening";
import { Glass, GlassIcon, MenuLayer, Segments } from "../parts";
import { Lyrics } from "../screens/Lyrics";
import { PlayerBar } from "../screens/Player";
import { Queue } from "../screens/Queue";
import { Sheets } from "../screens/Sheets";
import { TopBar } from "../TopBar";
import { tracks } from "./bridge";

const wall = [0, 3, 6, 1, 4, 7, 2, 5, 6, 0, 5, 3, 7, 2, 4, 1, 3, 5, 0, 6, 1, 7, 2, 4];

/** Over pictures this busy the glass is darker than over the app's own soft colours, so words stay readable. */
const shade = "rgba(26,8,20,0.52)";

/** The app's own tabs, buttons, lyrics, queue and player bar, at their real size and all connected. */
function Parts() {
  const { ready, current, replaying } = useApp(), back = useRef<HTMLDivElement>(null), [side, setSide] = useState<"queue" | "lyrics">("lyrics");
  useEffect(() => {
    if (matchMedia("(prefers-reduced-motion: reduce)").matches) return;
    // The records move a little against the glass, so you can see it bend them.
    const move = (event: PointerEvent) => { back.current!.style.translate = `${(0.5 - event.clientX / innerWidth) * 90}px ${(0.5 - event.clientY / innerHeight) * 60}px`; };
    addEventListener("pointermove", move);
    return () => removeEventListener("pointermove", move);
  }, []);
  if (!ready || !current) return null;
  return (
    <div className="window parts" onContextMenu={(event) => event.preventDefault()}>
      <div className="records" ref={back} aria-hidden>{wall.map((i, n) => <img key={n} src={files.cover(tracks[i])} alt="" />)}</div>
      <TopBar />
      <div className="buttons">
        <GlassIcon icon="addPlaylist" label="New playlist" onClick={() => app.open({ kind: "new", songs: [] })} />
        <GlassIcon icon="settings" label="Settings" onClick={() => app.open({ kind: "settings" })} />
        <GlassIcon icon="add" glyph={22} label="Add Music" selected onClick={() => void app.import()} />
      </div>
      <Glass radius={28} tint={shade} className="words"><Lyrics /></Glass>
      <Glass radius={25} tint={shade} className="next"><Queue /></Glass>
      <Glass radius={25} tint={shade} className="both">
        <Segments className="switch" radius={22} value={side} onChange={setSide} options={[{ id: "lyrics", label: "Lyrics", icon: "lyrics" }, { id: "queue", label: "Queue", icon: "list" }]} />
        {side === "lyrics" ? <Lyrics /> : <Queue />}
      </Glass>
      <div className="player"><PlayerBar /></div>
      <Sheets /><MenuLayer />
      {replaying && <Opening first built={() => {}} done={() => app.replay(false)} />}
    </div>
  );
}

void app.start().then(() => { app.prepare(tracks); createRoot(document.getElementById("root")!).render(<Parts />); });
