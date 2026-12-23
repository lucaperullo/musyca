import type { Word } from "./model";

/** Timed lyrics (LRC, with or without a time for each word) as words. Without word times, a line's
 * words share its length by their letters. The same rules as the phone apps'. */
export function parse(body: string, duration: number): Word[] {
  const rows: { start: number; text: string; line: number; enhanced: boolean }[] = [];
  let offset = 0;
  body.split(/\r?\n/).forEach((line, index) => {
    const shift = /^\[offset:\s*([+-]?\d+)/i.exec(line);
    if (shift) { offset = Number(shift[1]) / 1000; return; }
    const times = [...line.matchAll(/[[<](\d+):(\d+(?:\.\d+)?)[\]>]/g)];
    const enhanced = line.includes("<");
    times.forEach((time, i) => {
      const start = Number(time[1]) * 60 + Number(time[2]);
      const part = line.slice(time.index + time[0].length, times[i + 1]?.index).trim();
      if (!part && i + 1 < times.length && enhanced) return;
      const last = times[times.length - 1];
      // Several times before one text: the line repeats.
      const text = !enhanced && !part && times.length > 1 ? line.slice(last.index + last[0].length).trim() : part;
      rows.push({ start, text, line: index, enhanced });
    });
  });
  rows.sort((a, b) => a.start - b.start);
  const words: Word[] = [];
  rows.forEach((row, i) => {
    const parts = row.text.split(/\s+/).filter(Boolean);
    const next = rows[i + 1]?.start ?? Math.max(duration, row.start + 1);
    if (!parts.length || next <= row.start) return;
    if (row.enhanced && parts.length === 1) {
      words.push({ start: Math.max(0, row.start - offset), end: Math.max(0, next - offset), text: row.text, lineNumber: row.line });
      return;
    }
    const weights = parts.map((word) => Math.sqrt(Math.max(1, (word.match(/[\p{L}\p{N}]/gu) ?? []).length)));
    const weight = weights.reduce((a, b) => a + b, 0);
    const span = Math.min(next - row.start, Math.max(1.35, weight * 0.78));
    let cursor = row.start - offset;
    parts.forEach((text, n) => {
      const end = cursor + (span * weights[n]) / weight;
      if (end > 0) words.push({ start: Math.max(0, cursor), end, text, lineNumber: row.line });
      cursor = end;
    });
  });
  return words;
}

export function lines(words: Word[], stable = false): Word[][] {
  const all: Word[][] = [];
  let line: Word[] = [];
  for (const word of words) {
    const last = line.at(-1);
    if (last && (word.lineNumber !== last.lineNumber || line.length >= 9 || (!stable && word.start - last.end > 0.6)
      || (!stable && line.length >= 3 && ".!?,;".includes(last.text.at(-1) ?? " ")))) {
      all.push(line);
      line = [];
    }
    line.push(word);
  }
  if (line.length) all.push(line);
  return all;
}
