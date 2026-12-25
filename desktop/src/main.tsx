import { lazy, StrictMode, Suspense, useEffect, useLayoutEffect, useRef, useState } from "react";
import { createRoot } from "react-dom/client";
import "@fontsource-variable/inter";
import "@fontsource/open-runde/latin-600.css";
import "@fontsource/open-runde/latin-700.css";
import "./style.css";
import { app, useApp } from "./app";
import { Icon } from "./icons";
import { Opening } from "./opening";
import { Button, Cover, Glass, MenuLayer, Wash } from "./parts";
import { tabs } from "./tabs";
import { TopBar } from "./TopBar";

const Workspace = lazy(() => import("./screens/Workspace"));

function NoticeLayer() {
  const { notice } = useApp();
  if (!notice) return null;
  return (
    <div className={"notice" + (notice.icon === "alert" ? " alert" : "")} key={notice.id} role="status">
      <Glass radius={29} tint="rgba(20,10,16,0.62)">
        {notice.cover ? <Cover track={notice.cover} size={42} radius={12} /> : <i><Icon name={notice.icon as never ?? "check"} size={18} weight={2.4} /></i>}
        <span className="names"><b>{notice.title}</b>{notice.detail && <small>{notice.detail}</small>}</span>
        {notice.action ? <Button className="pill" onClick={() => { app.dismiss(); notice.run?.(); }}>{notice.action}</Button> : <Button className="icon" aria-label="Dismiss" onClick={() => app.dismiss()}><Icon name="close" size={16} /></Button>}
      </Glass>
    </div>
  );
}

function keys(event: KeyboardEvent) {
  const typing = (event.target as HTMLElement).closest?.("input:not([type=range]), textarea"), main = event.ctrlKey || event.metaKey;
  const run = (() => {
    // The media keys come here only while the system has not taken them for a song that plays.
    if (event.key === "MediaPlayPause") return () => app.toggle();
    if (event.key === "MediaTrackNext") return () => void app.next();
    if (event.key === "MediaTrackPrevious") return () => void app.previous();
    if (main && event.shiftKey && event.code === "Space") return () => app.toggle();
    if (main && !event.shiftKey && !event.altKey) {
      const tab = tabs[Number(event.key) - 1];
      if (tab) return () => app.go(tab.id);
      if (event.key === ",") return () => app.open(app.sheet?.kind === "settings" ? null : { kind: "settings" });
      if (event.key === "l") return () => app.expand(!app.expanded);
      if (event.key === "f") return () => app.go("search");
      if (!typing && event.key === "ArrowRight") return () => void app.next();
      if (!typing && event.key === "ArrowLeft") return () => void app.previous();
    }
    if (typing || main || event.altKey || app.sheet) return null;
    if (event.code === "Space" && (event.target === document.body || !(event.target as HTMLElement).closest("button, [role=menu]"))) return () => app.toggle();
    if (event.key === "Escape" && app.karaoke) return () => app.setKaraoke(false);
    if (event.key === "Escape" && app.expanded) return () => app.expand(false);
    if (event.key === "Escape" && app.peek) return () => app.showQueue(false);
    return null;
  })();
  if (run) { event.preventDefault(); run(); }
}

/** While something large moves, panes blur without bending the light. Nobody sees the difference in
 * motion, and the graphics chip keeps up. */
function useCalm(...causes: unknown[]) {
  const first = useRef(true);
  useLayoutEffect(() => {
    if (first.current) { first.current = false; return; }
    const root = document.documentElement;
    root.classList.add("moving");
    const timer = setTimeout(() => root.classList.remove("moving"), 560);
    return () => clearTimeout(timer);
  }, causes);
}

function Window() {
  const { ready, platform, current, replaying, expanded, sheet } = useApp(), [stage, setStage] = useState<"playing" | "loading" | "done">("playing"), [first] = useState(() => !app.settings.openedBefore);
  useEffect(() => { addEventListener("keydown", keys); return () => removeEventListener("keydown", keys); }, []);
  useCalm(expanded, sheet?.kind);
  if (!ready) return null;
  const panel = app.queueShown;
  return (
    <div className={`window ${platform}` + (panel ? " with-queue" : "") + (current ? " with-bar" : "")}>
      {stage !== "playing" && <div className="behind" inert={stage !== "done"}>
        <Wash track={current} immersive window /><TopBar /><Suspense><Workspace /></Suspense><NoticeLayer /><MenuLayer />
      </div>}
      {stage !== "done" && <Opening first={first} built={() => setStage("loading")} done={() => { setStage("done"); app.settle(); if (first) app.change("openedBefore", true); }} />}
      {stage === "done" && replaying && <Opening first built={() => {}} done={() => app.replay(false)} />}
    </div>
  );
}

void app.start().then(() => createRoot(document.getElementById("root")!).render(<StrictMode><Window /></StrictMode>));
