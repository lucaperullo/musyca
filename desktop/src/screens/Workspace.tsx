import { useState, type CSSProperties } from "react";
import { app, useApp, type Tab } from "../app";
import { Glass } from "../parts";
import { Discover } from "./Discover";
import { Favourites } from "./Favourites";
import { Karaoke } from "./Karaoke";
import { Library } from "./Library";
import { NowPlaying, PlayerBar } from "./Player";
import { Queue } from "./Queue";
import { Search } from "./Search";
import { Side } from "./Side";
import { Sheets } from "./Sheets";

const screens = { library: Library, discover: Discover, favourites: Favourites, search: Search };
const order = Object.keys(screens) as Tab[];

/** The music in the middle, what comes next on the right, and the player underneath. Wide windows have
 * your playlists on the left. */
export default function Workspace() {
  const { tab, current, expanded, karaoke, narrow, peek } = useApp(), Screen = screens[tab], [step, setStep] = useState({ tab, way: 0 });
  // Each page comes in from the side its tab is on.
  if (step.tab !== tab) setStep({ tab, way: Math.sign(order.indexOf(tab) - order.indexOf(step.tab)) });
  return <>
    <div className="workspace" inert={expanded || karaoke}>
      <Side />
      <main className="content" style={{ "--way": step.way } as CSSProperties}><Screen key={tab} /></main>
      {narrow && <div className={"scrim" + (peek ? " on" : "")} onPointerDown={() => app.showQueue(false)} />}
      {current && <Glass radius={25} thick={narrow} tint={narrow ? "rgba(34,22,30,0.58)" : undefined} blur={narrow ? 13 : 7} className="queue-pane" inert={!app.queueShown}><Queue /></Glass>}
      <PlayerBar />
    </div>
    <NowPlaying />
    <Karaoke />
    <Sheets />
  </>;
}
