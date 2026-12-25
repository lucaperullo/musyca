import { useEffect, useRef, useState, type CSSProperties, type KeyboardEvent, type PointerEvent } from "react";
import { app, useApp } from "../app";
import { Icon } from "../icons";
import { Cover, Empty, GlassIcon, Spinner, Wash } from "../parts";
import { SingAlong } from "./Lyrics";
import { PlayButton, Rail, Skip } from "./Player";

const KNOB = 48;
/** The singer's volume: a click turns it down, and up and down it can be drawn to where one likes it. */
export function SingerVolume() {
  const { singer: { on, level }, seeking, singable } = useApp(), held = useRef<{ y: number; level: number; moved: boolean } | null>(null);
  if (!singable) return null;
  const down = (event: PointerEvent<HTMLDivElement>) => { event.currentTarget.setPointerCapture(event.pointerId); held.current = { y: event.clientY, level, moved: false }; };
  const move = (event: PointerEvent<HTMLDivElement>) => {
    const from = held.current;
    if (!from || !on || (!from.moved && Math.abs(event.clientY - from.y) < 4)) return;
    from.moved = true;
    app.setSinger(true, from.level + (from.y - event.clientY) / (event.currentTarget.clientHeight - KNOB));
  };
  const up = () => { if (held.current && !held.current.moved) app.setSinger(!on); held.current = null; };
  const keys = (event: KeyboardEvent) => {
    const by = { ArrowUp: 0.1, ArrowRight: 0.1, ArrowDown: -0.1, ArrowLeft: -0.1 }[event.key];
    if (by) app.setSinger(true, (on ? level : 1) + by); else if (event.key === "Enter" || event.key === " ") app.setSinger(!on); else return;
    event.preventDefault();
    event.stopPropagation();
  };
  return (
    <div className={"singer" + (on ? " on" : "") + (on && seeking ? " seeking" : "")} style={{ "--level": level } as CSSProperties} role="slider" tabIndex={0} title={on ? "Singer’s volume. Click to bring the singer back" : "Turn the singer down"}
      aria-label="Singer’s volume" aria-orientation="vertical" aria-valuemin={0} aria-valuemax={100} aria-valuenow={Math.round((on ? level : 1) * 100)}
      onPointerDown={down} onPointerMove={move} onPointerUp={up} onPointerCancel={() => { held.current = null; }} onKeyDown={keys}><i /><Icon name="mic" size={21} /></div>
  );
}

/** Karaoke across the whole window, with the singer as quiet as can be. */
export function Karaoke() {
  const { karaoke, current, lines, untimed, finding, lyricFailure, byline, playing } = useApp(), [idle, setIdle] = useState(false), box = useRef<HTMLDivElement>(null);
  const shown = karaoke && !!current;
  // The controls step back while one sings.
  useEffect(() => {
    if (!shown) return;
    let timer = 0;
    const wake = () => { setIdle(false); clearTimeout(timer); timer = window.setTimeout(() => setIdle(true), 3500); };
    app.reading(1);
    wake();
    box.current?.focus({ preventScroll: true });
    for (const name of ["pointermove", "pointerdown", "keydown"]) addEventListener(name, wake);
    return () => { app.reading(-1); clearTimeout(timer); for (const name of ["pointermove", "pointerdown", "keydown"]) removeEventListener(name, wake); };
  }, [shown]);
  if (!shown) return null;
  return (
    <div ref={box} tabIndex={-1} className={"karaoke" + (idle && playing ? " idle" : "")} role="dialog" aria-modal="true" aria-label="Karaoke">
      <Wash track={current} immersive />
      <header><Cover track={current} size={52} radius={11} /><span className="names"><b>{current.title}</b><small>{byline}</small></span><GlassIcon size={42} glyph={18} icon="close" label="Close karaoke  Esc" onClick={() => app.setKaraoke(false)} /></header>
      <div className="words">
        {lines.length && !untimed ? <SingAlong lines={lines} dots /> : untimed && untimed !== "Instrumental" ? <div className="scroll plain">{untimed}</div>
          : finding ? <p className="waiting"><Spinner label="Finding lyrics…" /></p> : <Empty icon="mic" title={untimed ?? "No lyrics"}>{untimed ? undefined : lyricFailure ?? "No timed lyrics found for this song."}</Empty>}
        <SingerVolume />
      </div>
      <footer><Skip by={-1} size={34} /><PlayButton size={52} glyph={28} /><Skip by={1} size={34} /><Rail /></footer>
    </div>
  );
}
