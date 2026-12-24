import { useEffect, useState } from "react";
import { app, useApp } from "./app";
import { Icon } from "./icons";
import { system } from "./model";
import { Button, Segments } from "./parts";
import { tabs } from "./tabs";

/** The three lights of a Mac, for windows that have no buttons of their own. */
function Lights() {
  const [front, setFront] = useState(true);
  useEffect(() => {
    const on = () => setFront(true), off = () => setFront(false);
    addEventListener("focus", on);
    addEventListener("blur", off);
    return () => { removeEventListener("focus", on); removeEventListener("blur", off); };
  }, []);
  return (
    <div className={"lights" + (front ? "" : " away")}>
      {([["close", "Close", "M3.6 3.6l4.8 4.8M8.4 3.6L3.6 8.4"], ["minimise", "Minimise", "M3 6h6"], ["zoom", "Maximise", "M6 3v6M3 6h6"]] as const).map(([action, label, sign]) => (
        <button key={action} type="button" tabIndex={-1} className={action} aria-label={label} title={label} onClick={() => void system.frame(action)}><svg viewBox="0 0 12 12" aria-hidden><path d={sign} /></svg></button>
      ))}
    </div>
  );
}

/** The top of the window. Only the tabs are glass. Pages start clear of them, scroll up to the top of
 * the window, and bend as they pass under the tabs. */
export function TopBar() {
  const { tab, place, platform, sheet } = useApp(), mac = platform === "darwin", [under, setUnder] = useState(false);
  useEffect(() => {
    const look = ({ target }: Event) => { if (target instanceof Element && target.matches(".page > .scroll")) setUnder(target.scrollTop > 12); };
    addEventListener("scroll", look, { capture: true, passive: true });
    return () => removeEventListener("scroll", look, { capture: true });
  }, []);
  useEffect(() => setUnder(false), [tab, place]);
  return (
    <header className={"titlebar" + (under ? " under" : "")}>
      {!mac && <Lights />}
      <b className="name">Musyca</b>
      <Segments className="tabs" options={tabs} value={tab} onChange={(id) => app.go(id)} />
      {!mac && <Button className="gear" aria-label="Settings" title="Settings  Ctrl+," aria-pressed={sheet?.kind === "settings"} onClick={() => app.open(sheet?.kind === "settings" ? null : { kind: "settings" })}><Icon name="settings" size={17} weight={1.9} /></Button>}
    </header>
  );
}
