import { memo, useEffect, useRef, useState } from "react";
import { app, useApp } from "../app";
import { Icon } from "../icons";
import type { Word } from "../model";
import { Button, contextMenu, Empty, Spinner } from "../parts";
import { SingerVolume } from "./Karaoke";

/** One line. Each word carries how much of it has been sung, from 0 to 1, in `--sung`. */
const Line = memo(function Line({ words, index }: { words: Word[]; index: number }) {
  const go = () => app.seek(words[0].start - app.shift);
  return (
    <button type="button" className="lyric" data-line={index} dir="auto" onClick={go} onContextMenu={contextMenu(() => [
      !app.shared && { label: "Loop this line", icon: "repeatOne", run: () => app.loopLine(words) }, { label: "Jump to line", icon: "play", run: go },
    ])}>{words.map((word, i) => <span key={i} data-text={word.text}>{word.text}</span>).flatMap((it, i) => (i ? [" ", it] : [it]))}</button>
  );
});

/** `dots`: three of them count down to the singing after a while without words. */
export function SingAlong({ lines, dots }: { lines: Word[][]; dots?: boolean }) {
  const box = useRef<HTMLDivElement>(null), count = useRef<HTMLDivElement>(null);
  useEffect(() => {
    const view = box.current!, rows = [...view.querySelectorAll<HTMLElement>("[data-line]")], calm = matchMedia("(prefers-reduced-motion: reduce)").matches;
    let frame = 0, shown = -1, touched = 0, last = -1;
    const reading = () => { touched = performance.now(); };
    view.addEventListener("wheel", reading, { passive: true });
    const paint = () => {
      frame = requestAnimationFrame(paint);
      if (!app.playing && shown >= 0 && Math.abs(app.elapsed + app.shift - last) < 0.001) return;
      const at = app.elapsed + app.shift;
      last = at;
      let low = 0, high = lines.length;
      while (low < high) { const mid = (low + high) >> 1; if (lines[mid][0].start <= at) low = mid + 1; else high = mid; }
      const index = Math.max(0, low - 1), row = rows[index];
      if (!row) return;
      if (index !== shown) {
        rows[shown]?.classList.remove("active");
        row.classList.add("active");
        // Someone reading ahead keeps their place for a moment.
        if (performance.now() - touched > 2500) view.scrollTo({ top: row.offsetTop - view.clientHeight * 0.38 + row.offsetHeight / 2, behavior: calm || Math.abs(index - shown) > 1 ? "instant" : "smooth" });
        shown = index;
      }
      if (count.current) {
        const next = lines[low], left = next ? next[0].start - at : 9, before = low ? lines[low - 1].at(-1)!.end : 0;
        const waits = left > 0 && left < 4 && before <= at && next[0].start - before > 5;
        [...count.current.children].forEach((dot, i) => { (dot as HTMLElement).style.opacity = String(waits ? Math.min(1, Math.max(0.18, left - (2 - i))) : 0); });
      }
      const words = lines[index], singing = at >= words[0].start && at <= words.at(-1)!.end + 0.4;
      row.classList.toggle("singing", singing);
      if (singing) [...row.children].forEach((word, i) => {
        const { start, end } = words[i], sung = Math.max(0, Math.min(1, (at - start) / Math.max(end - start, 0.01)));
        (word as HTMLElement).style.setProperty("--sung", (sung * 100).toFixed(1) + "%");
      });
    };
    paint();
    return () => { cancelAnimationFrame(frame); view.removeEventListener("wheel", reading); };
  }, [lines]);
  return <>
    {dots && <div ref={count} className="count" aria-hidden><i /><i /><i /></div>}
    <div ref={box} className="sing scroll">{lines.map((words, i) => <Line key={i} words={words} index={i} />)}</div>
  </>;
}

export function Lyrics() {
  // Someone reads along: the engine looks for the voice before it is asked to turn it down.
  useEffect(() => { app.reading(1); return () => app.reading(-1); }, []);
  const { lines, untimed, finding, lyricFailure, shift, practice, shared, settings, singer, singable } = useApp(), [tuning, setTuning] = useState(false);
  if (untimed === "Instrumental") return <Empty icon="wave" title="Instrumental" />;
  if (untimed) return <div className={"lyrics " + settings.lyricsSize}><div className="scroll plain">{untimed}</div><p className="hint"><Icon name="text" size={13} /> No timing available</p></div>;
  if (!lines.length) return finding ? <p className="waiting"><Spinner label="Finding lyrics…" /></p> : (
    <Empty icon="mic" title="Karaoke" action={<Button className="pill" onClick={() => void app.importLyrics()}>Import LRC file</Button>}>{lyricFailure ?? "No timed lyrics found for this song."}</Empty>
  );
  return (
    <div className={"lyrics " + settings.lyricsSize + (singable && singer.on ? " with-singer" : "")}>
      <SingAlong lines={lines} />
      <SingerVolume />
      <footer>
        <Button className="icon tab" aria-label="Find a line" title="Find a line" onClick={() => app.open({ kind: "finder" })}><Icon name="search" size={19} /></Button>
        {shared ? <span className="timing"><Icon name="wave" size={14} />Shared timing</span> : <span className="tuner">
          {tuning && <span className="tune"><Button aria-label="Earlier" onClick={() => app.setShift(shift - 0.1)}><Icon name="minus" size={14} weight={2.6} /></Button><b>{(shift < 0 ? "−" : "+") + Math.abs(shift).toFixed(1)} s</b>
            <Button aria-label="Later" onClick={() => app.setShift(shift + 0.1)}><Icon name="add" size={14} weight={2.6} /></Button><Button className="text" onClick={() => app.setShift(0)}>Reset</Button></span>}
          <Button className="timing" aria-expanded={tuning} title="Adjust lyric timing" onClick={() => setTuning(!tuning)}><Icon name="sliders" size={14} />Timing{Math.abs(shift) > 0.01 && ` ${shift > 0 ? "+" : "−"}${Math.abs(shift).toFixed(1)} s`}</Button>
        </span>}
        <span className="ends"><Button className="icon tab" aria-label="Karaoke in the whole window" title="Karaoke in the whole window" onClick={() => app.setKaraoke(true)}><Icon name="diagonal" size={17} /></Button>
        {shared ? null : <Button className={"icon tab" + (practice ? " on" : "")} aria-pressed={!!practice} aria-label={practice ? "Stop looping" : "Loop line"} title={practice ? "Stop looping" : "Loop line"} onClick={() => app.loopCurrent()}><Icon name="repeatOne" size={19} /></Button>}</span>
      </footer>
    </div>
  );
}
