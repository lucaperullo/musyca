import { useEffect, useLayoutEffect, useRef, useState, type KeyboardEvent, type PointerEvent } from "react";
import { app, useApp } from "../app";
import { Icon } from "../icons";
import { stamp } from "../model";
import { Button, Cover, dislikeActions, DislikeButton, Glass, GlassIcon, HeartButton, MenuButton, Segments, Slider, Spinner, Wash, type Item } from "../parts";
import { Lyrics } from "./Lyrics";
import { Queue } from "./Queue";

/** The song's position. It moves by itself, without the rest of the screen redrawing. */
export function Rail({ asleep }: { asleep?: boolean }) {
  const { duration, playing, buffering } = useApp(), box = useRef<HTMLDivElement>(null), held = useRef<number | null>(null), [dragging, setDragging] = useState(false);
  const paint = useRef(() => {});
  useEffect(() => {
    const [bar, from, to] = ["i", "time", "time + time"].map((it) => box.current!.querySelector<HTMLElement>(it)!);
    paint.current = () => {
      const length = Math.max(app.duration, 0.01), part = held.current ?? Math.min(1, Math.max(0, app.elapsed / length));
      bar.style.transform = `translateX(${((part - 1) * 100).toFixed(3)}%)`;
      const a = stamp(part * length), b = app.duration > 0 ? "−" + stamp(length - part * length) : "–:––";
      if (from.textContent !== a) { from.textContent = a; box.current!.setAttribute("aria-valuenow", String(Math.round(part * length))); }
      if (to.textContent !== b) to.textContent = b;
    };
  }, []);
  // Five times a second is all the eye can see here, and every change makes the glass below redraw.
  const moving = playing && !buffering && !asleep;
  useEffect(() => {
    if (!moving) return;
    const timer = setInterval(() => { if (!document.hidden) paint.current(); }, 200);
    return () => clearInterval(timer);
  }, [moving]);
  useEffect(() => paint.current());
  const place = (event: PointerEvent<HTMLDivElement>) => { const { left, width } = event.currentTarget.getBoundingClientRect(); held.current = Math.min(1, Math.max(0, (event.clientX - left) / width)); };
  const keys = (event: KeyboardEvent) => {
    const by = { ArrowRight: 10, ArrowUp: 10, ArrowLeft: -10, ArrowDown: -10 }[event.key];
    if (by) { event.preventDefault(); app.seek(app.elapsed + by); }
  };
  return (
    <div ref={box} className={"rail" + (dragging ? " held" : "") + (playing && buffering ? " stalled" : "")} role="slider" tabIndex={0} aria-label="Song position" aria-valuemin={0} aria-valuemax={Math.round(duration)} aria-valuenow={0} onKeyDown={keys}>
      <div onPointerDown={(event) => { event.currentTarget.setPointerCapture(event.pointerId); place(event); setDragging(true); }} onPointerMove={(event) => { if (held.current !== null) { place(event); paint.current(); } }}
        onPointerUp={() => { if (held.current !== null && app.duration > 0) app.seek(held.current * app.duration); held.current = null; setDragging(false); }} onPointerCancel={() => { held.current = null; setDragging(false); }}><span><i /></span></div>
      <p><time /><time /></p>
    </div>
  );
}

const Volume = () => { const { volume, shared, home, tv } = useApp(); return <div className="volume"><Icon name="quiet" size={17} /><Slider value={volume} label={tv ? `${tv.name} volume` : shared ? `${home!.name} volume` : "Volume"} onChange={(value, done) => app.setVolume(value, done)} /><Icon name="loud" size={19} /></div>; };

export function PlayButton({ size, glyph }: { size: number; glyph: number }) {
  const { playing, buffering } = useApp();
  return (
    <Button className="play" style={{ width: size, height: size }} aria-label={playing ? "Pause" : "Play"} onClick={() => app.toggle()}>
      {buffering && playing ? <Spinner /> : <Icon name={playing ? "pause" : "play"} size={glyph} />}
    </Button>
  );
}
export const Skip = ({ by, size, className = "" }: { by: 1 | -1; size: number; className?: string }) => (
  <Button className={"icon skip " + className} aria-label={by > 0 ? "Next" : "Previous"} title={by > 0 ? "Next" : "Previous"} onClick={() => void (by > 0 ? app.next() : app.previous())}><Icon name={by > 0 ? "skip" : "rewind"} size={size} /></Button>
);

export function PlayerBar() {
  const { current, expanded, byline } = useApp();
  if (!current) return null;
  return (
    <Glass radius={24} tone="bar" className="bar" role="region" aria-label="Player">
      <Button className="song" title="Now Playing  Ctrl+L" onClick={() => app.expand(true)}><Cover track={current} size={46} radius={10} /><span className="names"><b>{current.title}</b><small>{byline}</small></span></Button>
      <HeartButton track={current} small /><DislikeButton track={current} size={34} />
      <span className="transport"><Skip by={-1} size={28} /><PlayButton size={42} glyph={24} /><Skip by={1} size={28} /></span>
      <Rail asleep={expanded} />
      <Volume />
      <Button className={"icon list" + (app.queueShown ? " pink" : "")} aria-pressed={app.queueShown} aria-label={app.queueShown ? "Hide queue" : "Show queue"} title={app.queueShown ? "Hide queue" : "Show queue"} onClick={() => app.showQueue(!app.queueShown)}><Icon name="list" size={21} weight={2.4} /></Button>
      <Button className="icon" aria-label="Expand player" title="Expand player" onClick={() => app.expand(true)}><Icon name="diagonal" size={18} /></Button>
    </Glass>
  );
}

function SleepButton() {
  const { sleep } = useApp(), [, tick] = useState(0);
  useEffect(() => { if (typeof sleep !== "number") return; const timer = setInterval(() => tick((it) => it + 1), 1000); return () => clearInterval(timer); }, [sleep]);
  return (
    <MenuButton className={"icon side" + (sleep === "off" ? "" : " on")} aria-label="Sleep timer" title="Sleep timer" items={() => [
      { label: "End of Song", icon: "queue", run: () => app.setSleep("song") }, ...[10, 15, 30, 45, 60].map((m): Item => ({ label: `${m} minutes`, run: () => app.setSleep(Date.now() + m * 60_000) })),
      { label: "Custom…", icon: "clock", run: () => app.open({ kind: "timer" }) }, sleep !== "off" && "line", sleep !== "off" && { label: "Cancel Timer", icon: "close", danger: true, run: () => app.setSleep("off") },
    ]}><Icon name={sleep === "off" ? "moon" : "moonFilled"} size={18} />{sleep !== "off" && <small>{sleep === "song" ? "End" : stamp((sleep - Date.now()) / 1000)}</small>}</MenuButton>
  );
}

function Transport() {
  const { shared, repeat } = useApp();
  return (
    <div className="transport large">
      {!shared && <SleepButton />}
      <Skip by={-1} size={50} /><PlayButton size={74} glyph={36} /><Skip by={1} size={50} />
      {!shared && <Button className={"icon side" + (repeat === "off" ? "" : " on lit")} aria-label={"Repeat: " + repeat} title={"Repeat: " + repeat} onClick={() => app.cycleRepeat()}><Icon name={repeat === "song" ? "repeatOne" : "repeat"} size={19} /></Button>}
    </div>
  );
}

function Heading() {
  const { current, practice, lines, online, byline } = useApp(), song = current!;
  return (
    <div className="heading-now" key={song.key}>
      <span className="names"><b>{song.title}</b><small>{byline}</small></span>
      <HeartButton track={song} size={44} /><DislikeButton track={song} />
      <MenuButton className="dots" aria-label="Song options" items={() => [
        practice && { label: "Stop looping", icon: "repeatOne", run: () => app.loop(null) },
        lines.length > 0 && { label: "Find a line", icon: "find", run: () => app.open({ kind: "finder" }) },
        online && { label: "Add to home queue", icon: "speakers", run: () => void app.addToRoom([song]) },
        { label: "Add to Playlist", icon: "playlist", run: () => app.open({ kind: "choose", song }) },
        { label: "Import timed lyrics (.lrc)", icon: "text", run: () => void app.importLyrics() }, "line",
        ...dislikeActions(song),
      ]}><Icon name="more" size={18} /></MenuButton>
    </div>
  );
}

export const outputs = (): Item[] => {
  const { tv, home, route } = app;
  return [
    ...(home ? [
      { label: "Automatic", checked: !tv && route === "automatic", run: () => app.select("automatic") },
      { label: home.name, checked: !tv && route === "home", run: () => app.select("home") },
    ] : app.homes.map((it): Item => ({ label: `Join ${it.name}`, icon: "speakers", run: () => void app.join(it) }))),
    { label: `This ${app.device}`, checked: !tv && (!home || route === "here"), run: () => (home ? app.select("here") : app.leaveTV()) }, "line",
    ...(tv ? [{ label: tv.name, checked: true }, { label: "Disconnect", icon: "close" as const, run: () => app.leaveTV() }]
      : [{ label: "Play on a TV…", icon: "tv" as const, run: () => app.open({ kind: "settings", at: "tv" }) }]),
  ];
};
function Where({ glass }: { glass?: boolean }) {
  const { shared, home, device, tv } = useApp(), inside = <><Icon name={tv ? "tv" : shared ? "speakers" : "computer"} size={17} />{tv ? tv.name : shared ? home!.name : `This ${device}`}</>;
  return <span className="where-to">
    {shared && <Button className="pill slim" disabled={app.fetching} title={`Take the music off ${home!.name}`} onClick={() => app.select("here")}>{app.fetching ? "Fetching…" : "Play here"}</Button>}
    <MenuButton className="where" aria-label="Where music plays" items={outputs}>{glass ? <Glass radius={19}>{inside}</Glass> : inside}</MenuButton>
  </span>;
}

/** The cover travels between the bar and the big player, while the rest slides. */
function fly(player: HTMLElement, opening: boolean) {
  const small = document.querySelector<HTMLElement>(".bar .cover"), big = player.querySelector<HTMLElement>(".picture .cover");
  if (!small || !big || matchMedia("(prefers-reduced-motion: reduce)").matches) return;
  document.querySelectorAll(".flight").forEach((it) => it.remove());
  const from = small.getBoundingClientRect(), box = big.getBoundingClientRect(), slid = player.getBoundingClientRect().top - player.parentElement!.getBoundingClientRect().top - player.offsetTop;
  if (!box.width || !from.width) return;
  const to = { left: box.left, top: box.top - slid, width: box.width }, cover = document.createElement("div"), corner = parseFloat(getComputedStyle(big).borderRadius);
  cover.className = "flight";
  cover.append(...[...(big.querySelector("img.shown, svg") ? big : small).children].map((it) => it.cloneNode(true)));
  Object.assign(cover.style, { width: to.width + "px", height: to.width + "px" });
  document.body.append(cover);
  const ratio = from.width / to.width, there = { transform: `translate(${to.left}px, ${to.top}px) scale(1)`, borderRadius: corner + "px" }, here = { transform: `translate(${from.left}px, ${from.top}px) scale(${ratio})`, borderRadius: 10 / ratio + "px" };
  document.body.classList.add("flying");
  cover.animate(opening ? [here, there] : [there, here], { duration: opening ? 520 : 400, easing: getComputedStyle(document.documentElement).getPropertyValue(opening ? "--spring" : "--glide"), fill: "both" }).onfinish = () => {
    cover.remove();
    if (!document.querySelector(".flight")) document.body.classList.remove("flying");
  };
}

let panel: "queue" | "lyrics" = "queue";
/** The big player. Wide windows show the picture beside the queue or the lyrics; narrow ones are
 * The iPhone app's player. */
export function NowPlaying() {
  const { expanded, current, failure, shared } = useApp(), [side, setSide] = useState(panel), [small, setSmall] = useState<"queue" | "lyrics" | null>(null), [mounted, setMounted] = useState(false), [awake, setAwake] = useState(false);
  const [width, setWidth] = useState(innerWidth), wide = width >= 800, box = useRef<HTMLDivElement>(null), before = useRef(expanded);
  useEffect(() => { const size = () => setWidth(innerWidth); addEventListener("resize", size); return () => removeEventListener("resize", size); }, []);
  // The big player is built when nothing else is going on, so that opening it is only a movement.
  useEffect(() => { if (mounted || !current) return; const id = requestIdleCallback(() => setMounted(true), { timeout: 2500 }); return () => cancelIdleCallback(id); }, [mounted, !current]);
  useLayoutEffect(() => {
    if (before.current === expanded) return;
    before.current = expanded;
    if (expanded) { setMounted(true); setAwake(true); box.current?.focus({ preventScroll: true }); }
    if (box.current) fly(box.current, expanded);
    if (expanded) return;
    const timer = setTimeout(() => setAwake(false), 420);
    return () => clearTimeout(timer);
  }, [expanded]);
  useEffect(() => { if (app.test === "lyrics") { setSide("lyrics"); setSmall("lyrics"); } }, []);
  if (!current || (!expanded && !mounted)) return null;
  const close = () => app.expand(false), choose = (id: "queue" | "lyrics") => { panel = id; setSide(id); }, swap = (id: "queue" | "lyrics") => setSmall(small === id ? null : id);
  return (
    <div className={"presentation" + (expanded && mounted ? " open" : "")} inert={!expanded || app.karaoke}>
      <div ref={box} tabIndex={-1} className={"now-playing " + (wide ? "desk" : "phone") + (small ? " compact" : "") + (shared ? " shared" : "") + (app.playing ? "" : " paused")} role="dialog" aria-label="Now Playing">
        <Wash track={current} immersive />
        {wide ? <div className="desk-in">
          <header><GlassIcon size={38} glyph={18} icon="down" label="Minimise player" onClick={close} /><b>Now Playing</b><Where glass /></header>
          <main>
            <section className="stage">
              <div className="picture"><Cover key={current.key} track={current} radius={21} large /></div>
              <Heading />{failure && <p className="failure" role="alert">{failure}</p>}<Rail asleep={!awake} /><Transport /><Volume />
            </section>
            <section className="side">
              <Segments className="switch" radius={22} value={side} onChange={choose} options={[{ id: "queue", label: "Queue", icon: "list" }, { id: "lyrics", label: "Lyrics", icon: "lyrics" }]} />
              {side === "queue" ? <Queue /> : awake && <Lyrics />}
            </section>
          </main>
        </div> : <div className="phone-in">
          <Button className="grip" aria-label="Minimise player" onClick={close}><i /></Button>
          <div className="stage">
            <div className="picture"><Cover key={current.key} track={current} radius={16} large /></div><Heading />
            {small && <div className="over-stage">{small === "queue" ? <Queue /> : awake && <Lyrics />}</div>}
          </div>
          {failure && <p className="failure" role="alert">{failure}</p>}
          <Rail asleep={!awake} /><Transport /><Volume />
          <footer>
            <Button className={"icon tab" + (small === "lyrics" ? " on" : "")} aria-label="Karaoke" aria-pressed={small === "lyrics"} onClick={() => swap("lyrics")}><Icon name="lyrics" size={22} /></Button><Where />
            <Button className={"icon tab" + (small === "queue" ? " on" : "")} aria-label="Queue" aria-pressed={small === "queue"} onClick={() => swap("queue")}><Icon name="list" size={22} weight={2.4} /></Button>
          </footer>
        </div>}
      </div>
    </div>
  );
}
