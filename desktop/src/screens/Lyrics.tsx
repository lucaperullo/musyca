import { memo, useEffect, useRef, useState } from "react";
import { app, useApp } from "../app";
import { Icon } from "../icons";
import type { Word } from "../model";
import { Button, contextMenu, Empty, Spinner } from "../parts";

/** One line. Each word carries how much of it has been sung, from 0 to 1, in `--sung`. */
const Line = memo(function Line({ words, index }: { words: Word[]; index: number }) {
  const go = () => app.seek(words[0].start - app.shift);
  return (
    <button type="button" className="lyric" data-line={index} dir="auto" onClick={go} onContextMenu={contextMenu(() => [
      !app.shared && { label: "Loop this line", icon: "repeatOne", run: () => app.loopLine(words) }, { label: "Jump to line", icon: "play", run: go },
    ])}>{words.map((word, i) => <span key={i} data-text={word.text}>{word.text}</span>).flatMap((it, i) => (i ? [" ", it] : [it]))}</button>
  );
});

function SingAlong({ lines }: { lines: Word[][] }) {
  const box = useRef<HTMLDivElement>(null);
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
  return <div ref={box} className="sing scroll">{lines.map((words, i) => <Line key={i} words={words} index={i} />)}</div>;
}

export function Lyrics() {
  const { lines, untimed, finding, lyricFailure, shift, practice, shared, settings } = useApp(), [tuning, setTuning] = useState(false);
  if (untimed === "Instrumental") return <Empty icon="wave" title="Instrumental" />;
  if (untimed) return <div className={"lyrics " + settings.lyricsSize}><div className="scroll plain">{untimed}</div><p className="hint"><Icon name="text" size={13} /> No timing available</p></div>;
  if (!lines.length) return finding ? <p className="waiting"><Spinner label="Finding lyrics…" /></p> : (
    <Empty icon="mic" title="Karaoke" action={<Button className="pill" onClick={() => void app.importLyrics()}>Import LRC file</Button>}>{lyricFailure ?? "No timed lyrics found for this song."}</Empty>
  );
  return (
    <div className={"lyrics " + settings.lyricsSize}>
      <SingAlong lines={lines} />
      <footer>
        <Button className="icon tab" aria-label="Find a line" title="Find a line" onClick={() => app.open({ kind: "finder" })}><Icon name="search" size={19} /></Button>
        {shared ? <span className="timing"><Icon name="wave" size={14} />Shared timing</span> : <span className="tuner">
          {tuning && <span className="tune"><Button aria-label="Earlier" onClick={() => app.setShift(shift - 0.1)}><Icon name="minus" size={14} weight={2.6} /></Button><b>{(shift < 0 ? "−" : "+") + Math.abs(shift).toFixed(1)} s</b>
            <Button aria-label="Later" onClick={() => app.setShift(shift + 0.1)}><Icon name="add" size={14} weight={2.6} /></Button><Button className="text" onClick={() => app.setShift(0)}>Reset</Button></span>}
          <Button className="timing" aria-expanded={tuning} title="Adjust lyric timing" onClick={() => setTuning(!tuning)}><Icon name="sliders" size={14} />Timing{Math.abs(shift) > 0.01 && ` ${shift > 0 ? "+" : "−"}${Math.abs(shift).toFixed(1)} s`}</Button>
        </span>}
        {shared ? <span /> : <Button className={"icon tab" + (practice ? " on" : "")} aria-pressed={!!practice} aria-label={practice ? "Stop looping" : "Loop line"} title={practice ? "Stop looping" : "Loop line"} onClick={() => app.loopCurrent()}><Icon name="repeatOne" size={19} /></Button>}
      </footer>
    </div>
  );
}
