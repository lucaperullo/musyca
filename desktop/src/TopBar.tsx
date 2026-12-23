import { useEffect, useState } from "react";
import { app, useApp } from "./app";
import { Segments } from "./parts";
import { tabs } from "./tabs";

/** The top of the window. Only the tabs are glass. Pages start clear of them, scroll up to the top of
 * the window, and bend as they pass under the tabs. */
export function TopBar() {
  const { tab, place } = useApp(), [under, setUnder] = useState(false);
  useEffect(() => {
    const look = ({ target }: Event) => { if (target instanceof Element && target.matches(".page > .scroll")) setUnder(target.scrollTop > 12); };
    addEventListener("scroll", look, { capture: true, passive: true });
    return () => removeEventListener("scroll", look, { capture: true });
  }, []);
  useEffect(() => setUnder(false), [tab, place]);
  return (
    <header className={"titlebar" + (under ? " under" : "")}>
      <b className="name">Musyca</b>
      <Segments className="tabs" options={tabs} value={tab} onChange={(id) => app.go(id)} />
    </header>
  );
}
