import {
  memo, useCallback, useEffect, useLayoutEffect, useRef, useState, useSyncExternalStore,
  type ButtonHTMLAttributes, type CSSProperties, type DragEvent, type HTMLAttributes, type MouseEvent, type PointerEvent, type ReactNode,
} from "react";
import { createPortal } from "react-dom";
import { LiquidGlass } from "simple-liquid-glass";
import { app, useApp } from "./app";
import { palette, plain, type Palette } from "./colour";
import { dislikes } from "./dislikes";
import { Icon, type IconName } from "./icons";
import { artwork, shuffled, stamp, system, type Track } from "./model";

// ---- Glass

/** Clear glass with a soft bend at its edge. The light on the edge is drawn in style.css (--rim). */
const optics = { strength: 0.12, depth: 0.12, curvature: 0, bend: 0.6, bendWidth: 0.22, sheen: 0, specular: 0, glow: 0 };
/** What the glass adds to the colours behind it, measured on Musica. */
const fills = { regular: "rgba(255,255,255,0.1)", bar: "rgba(255,255,255,0.074)", button: "rgba(255,255,255,0.093)" };

const Pane = memo(function Pane({ radius, tint, blur }: { radius: number; tint: string; blur: number }) {
  return <LiquidGlass className="pane" style={{ position: "absolute", inset: 0, width: "100%", height: "100%" }} refraction="lens" lensProfile="material" lensOptions={optics}
    radius={radius} blur={blur} frost={0} saturation={116} dispersion={0} aberrationIntensity={0} glassColor={tint} borderColor="transparent" />;
});
const material = () => app.settings.glass;

/** A pane of simple-liquid-glass behind its content. It is a layer of its own, so a glass button on a
 * glass pane bends what the pane shows. In Settings it can be plainly frosted, or solid. `thick` glass blurs so much that bending would not show. */
export function Glass({ radius, tint, tone = "regular", blur = 7, thick, className = "", children, style, ...rest }: { radius: number; tint?: string; tone?: keyof typeof fills; blur?: number; thick?: boolean } & HTMLAttributes<HTMLDivElement>) {
  const chosen = useSyncExternalStore(app.subscribe, material), kind = thick && chosen === "clear" ? "frosted" : chosen, fill = tint ?? fills[tone];
  return (
    <div className={`glass ${kind} ${className}`} style={{ borderRadius: radius, ...style }} {...rest}>
      {kind === "clear" ? <Pane radius={radius} tint={fill} blur={blur} /> : <span className="pane" style={{ "--tint": fill, "--blur": blur * 2 + 6 + "px" } as CSSProperties} />}
      {children}
    </div>
  );
}

type Press = ButtonHTMLAttributes<HTMLButtonElement>;
export const Button = ({ className = "", ...rest }: Press) => <button type="button" className={"press " + className} {...rest} />;

export function GlassIcon({ icon, label, size = 44, glyph = 20, selected, ...rest }: { icon: IconName; label: string; size?: number; glyph?: number; selected?: boolean } & Press) {
  return (
    <Button aria-label={label} title={label} className={"glass-icon" + (selected ? " selected" : "")} style={{ width: size, height: size }} {...rest}>
      {selected ? <span className="glass"><Icon name={icon} size={glyph} weight={2.6} /></span> : <Glass radius={size / 2} tone="button"><Icon name={icon} size={glyph} weight={2.4} /></Glass>}
    </Button>
  );
}

const droplet = { strength: 0.09, depth: 0.14, curvature: 0, bend: 0.42, bendWidth: 0.26, sheen: 0, specular: 0, glow: 0 };
const calm = matchMedia("(prefers-reduced-motion: reduce)");

/** Two or more choices of one width. The chosen one lies on a pill. Touched, the pill lifts into a drop
 * of clear glass that follows the pointer, and settles on the nearest choice when it is let go. */
export function Segments<T extends string>({ options, value, onChange, className = "", radius = 18 }:
  { options: { id: T; label: string; icon?: IconName }[]; value: T; onChange: (id: T) => void; className?: string; radius?: number }) {
  const row = useRef<HTMLDivElement>(null), pill = useRef<HTMLSpanElement>(null), drop = useRef<HTMLSpanElement>(null);
  const [size, setSize] = useState({ width: 0, height: 0 });
  const chosen = options.findIndex((it) => it.id === value);
  const move = useRef({ x: 0, speed: 0, lift: 0, rise: 0, to: 0, held: false, dragged: false, frame: 0, then: 0 });

  const paint = useCallback(() => {
    const { x, speed, lift } = move.current, stretch = Math.min(0.13, Math.abs(speed) / 9000);
    pill.current!.style.transform = `translateX(${x}px) scale(${1 + stretch}, ${1 - stretch})`;
    pill.current!.style.opacity = String(1 - 0.8 * Math.min(1, lift));
    drop.current!.style.visibility = lift > 0.02 ? "visible" : "hidden";
    drop.current!.style.transform = `translateX(${x}px) scale(${(0.82 + 0.18 * lift) * (1 + stretch)}, ${(0.66 + 0.34 * lift) * (1 - stretch * 0.8)})`;
  }, []);
  const run = useCallback(() => {
    const it = move.current;
    if (calm.matches) { it.x = it.to; it.speed = it.lift = it.rise = 0; paint(); return; }
    if (it.frame) return;
    it.then = performance.now();
    const step = (now: number) => {
      for (let left = Math.min(0.034, (now - it.then) / 1000); left > 0; left -= 0.004) {
        const time = Math.min(0.004, left), up = it.held || Math.abs(it.to - it.x) > 9 ? 1 : 0;
        it.speed += (-520 * (it.x - it.to) - 38 * it.speed) * time; it.x += it.speed * time;
        it.rise += (-430 * (it.lift - up) - 33 * it.rise) * time; it.lift += it.rise * time;
      }
      it.then = now;
      const still = !it.held && Math.abs(it.x - it.to) < 0.15 && Math.abs(it.speed) < 4 && Math.abs(it.lift) < 0.01;
      if (still) { it.x = it.to; it.speed = it.lift = it.rise = 0; }
      paint();
      it.frame = still ? 0 : requestAnimationFrame(step);
    };
    it.frame = requestAnimationFrame(step);
  }, [paint]);

  useEffect(() => {
    const watch = new ResizeObserver(([{ contentRect: { width, height } }]) => setSize({ width: width / options.length, height }));
    watch.observe(row.current!);
    return () => { watch.disconnect(); cancelAnimationFrame(move.current.frame); move.current.frame = 0; };
  }, [options.length]);
  const placed = useRef(0);
  useEffect(() => {
    if (!size.width) return;
    const it = move.current;
    it.to = chosen * size.width;
    if (placed.current === size.width) return run();
    placed.current = size.width; it.x = it.to; paint();
    // The first drop makes the graphics chip stop and think. It does that now, when nobody is waiting.
    drop.current!.style.visibility = "visible"; drop.current!.style.transform = `translateX(${it.x}px) scale(.04)`;
    setTimeout(() => { if (!it.frame) paint(); }, 120);
  }, [chosen, size.width, paint, run]);

  const under = (event: PointerEvent) => { const box = row.current!.getBoundingClientRect(); return Math.min(box.width - size.width, Math.max(0, event.clientX - box.left - size.width / 2)); };
  const press = (event: PointerEvent<HTMLDivElement>) => {
    if (event.button) return;
    event.currentTarget.setPointerCapture(event.pointerId);
    Object.assign(move.current, { held: true, dragged: false, to: Math.round(under(event) / size.width) * size.width });
    run();
  };
  const drag = (event: PointerEvent) => { const it = move.current; if (it.held && (it.dragged || Math.abs(under(event) - it.to) > size.width * 0.5 + 4)) { it.dragged = true; it.to = under(event); run(); } };
  const release = (cancelled?: boolean) => {
    const it = move.current, at = cancelled ? chosen : Math.round(it.to / size.width);
    if (!it.held) return;
    it.held = false; it.to = at * size.width; run();
    // Also for the one already chosen: a tab closes what lies over its page.
    if (!cancelled) onChange(options[at].id);
  };
  const inside = (
      <div ref={row} role="tablist" onPointerDown={press} onPointerMove={drag} onPointerUp={() => release()} onPointerCancel={() => release(true)} onKeyDown={(event) => {
        const by = event.key === "ArrowRight" ? 1 : event.key === "ArrowLeft" ? -1 : 0;
        if (!by) return;
        const next = (chosen + by + options.length) % options.length;
        onChange(options[next].id);
        row.current?.querySelectorAll("button")[next]?.focus();
      }}>
        <span ref={pill} className="pill-thumb" style={{ width: size.width }}><i /></span>
        {options.map(({ id, label, icon }) => (
          <button key={id} type="button" role="tab" aria-label={label} title={icon && label} aria-selected={id === value} tabIndex={id === value ? 0 : -1} onClick={(event) => { if (!event.detail) onChange(id); }}>
            {icon && <Icon name={icon} size={17} weight={2.3} />}<span>{label}</span>
          </button>
        ))}
        <span ref={drop} className="drop" style={{ width: size.width }} aria-hidden>
          {size.width > 0 && <span className="glass"><LiquidGlass className="pane" style={{ position: "absolute", inset: 0, width: "100%", height: "100%" }} refraction="lens" lensProfile="material" lensOptions={droplet}
            radius={(size.height + 16) / 2} blur={0.25} frost={0} saturation={112} dispersion={30} aberrationIntensity={0.4} glassColor="rgba(255,255,255,0.01)" borderColor="transparent" /></span>}
        </span>
      </div>
  );
  return <Glass radius={radius} className={"segments " + className}>{inside}</Glass>;
}

// ---- Artwork

/** A song without a picture gets a sleeve in its own two colours, with the record half out. */
function Sleeve({ track }: { track: Track }) {
  const { top, side, bottom } = plain(track.key), id = "s" + track.key.slice(0, 24);
  return (
    <svg viewBox="0 0 100 100" className="art" aria-hidden>
      <defs>
        <linearGradient id={id} x1="0" y1="0" x2=".8" y2="1"><stop stopColor={top} /><stop offset=".5" stopColor={side} /><stop offset="1" stopColor={bottom} /></linearGradient>
        <linearGradient id={id + "b"} x1="0" y1="0" x2="0" y2="1"><stop stopColor={side} /><stop offset="1" stopColor={top} /></linearGradient>
      </defs>
      <rect width="100" height="100" fill={`url(#${id})`} />
      <circle cx="69" cy="50" r="43.5" fill="#000" fillOpacity=".72" />
      {[41, 37.5, 34, 30.5, 27, 23.5, 20].map((r) => <circle key={r} cx="69" cy="50" r={r} fill="none" stroke="#fff" strokeOpacity=".13" strokeWidth=".7" />)}
      <circle cx="69" cy="50" r="14.5" fill={side} /><circle cx="69" cy="50" r="2.5" fill="#000" fillOpacity=".78" />
      <rect width="41" height="100" fill={`url(#${id}b)`} />
      {[2, 4, 7, 5, 9, 6, 3].map((h, i) => <rect key={i} x={4.7 + i * 4.6} y={50 - h * 1.45} width="2.6" height={h * 2.9} rx="1.3" fill="#fff" fillOpacity=".9" />)}
    </svg>
  );
}

export const Cover = memo(function Cover({ track, size, radius = 10, large, className = "" }: { track: Track; size?: number; radius?: number; large?: boolean; className?: string }) {
  const address = artwork(track, large), preview = large && track.video ? artwork(track) : null;
  const [shown, setShown] = useState<string | null>(null), [failed, setFailed] = useState<string | null>(null);
  return (
    <span className={"cover " + className} style={{ borderRadius: radius, ...(size ? { width: size, height: size } : null) }}>
      {(shown !== address || !address) && (preview ? <img className="art" src={preview} alt="" /> : <Sleeve track={track} />)}
      {address && failed !== address && (
        <img key={address} className={"art" + (shown === address ? " shown" : " arriving")} src={address} alt="" loading={large ? "eager" : "lazy"} decoding="async" draggable={false}
          onLoad={() => setShown(address)} onError={() => setFailed(address)} />
      )}
    </span>
  );
});

/** The colours of a song's picture, behind everything. `window` shares them with the rest of the window. */
export function Wash({ track, immersive, window: shared }: { track?: Track | null; immersive?: boolean; window?: boolean }) {
  const [tones, setTones] = useState<Palette | null>(null), { colours } = useApp().settings;
  useEffect(() => {
    let current = true;
    if (track && colours) void palette(track).then((next) => { if (current) setTones(next); }); else setTones(null);
    return () => { current = false; };
  }, [track?.key, track?.saved, colours]);
  const { top, side, bottom } = tones ?? (colours ? { top: "#ff375f", side: "#5e5ce6", bottom: "#000000" } : { top: "#5a5460", side: "#3c3845", bottom: "#100e13" });
  useEffect(() => { if (shared) for (const [name, value] of [["--top", top], ["--side", side], ["--bottom", bottom]]) document.documentElement.style.setProperty(name, value); }, [shared, top, side, bottom]);
  return <div className={"wash" + (immersive ? " immersive" : "")} style={{ "--top": top, "--side": side, "--bottom": bottom } as CSSProperties} aria-hidden />;
}

// ---- Menus

export type Item = { label: string; icon?: IconName; run?: () => void; danger?: boolean; disabled?: boolean; checked?: boolean } | "line" | false | null | undefined;
type Open = { items: Exclude<Item, false | null | undefined>[]; x: number; y: number; right?: number; from: HTMLElement | null };
let showMenu: (menu: Open | null) => void = () => {};

const usable = (items: Item[]) => items.filter(Boolean) as Open["items"];
export const contextMenu = (items: () => Item[]) => (event: MouseEvent) => {
  event.preventDefault();
  showMenu({ items: usable(items()), x: event.clientX, y: event.clientY, from: event.currentTarget as HTMLElement });
};
export function MenuButton({ items, children, ...rest }: { items: () => Item[] } & Press) {
  const open = (event: MouseEvent<HTMLButtonElement>) => {
    const box = event.currentTarget.getBoundingClientRect();
    showMenu({ items: usable(items()), x: box.left, right: box.right, y: box.bottom + 6, from: event.currentTarget });
  };
  return <Button aria-haspopup="menu" onClick={open} {...rest}>{children}</Button>;
}

export function MenuLayer() {
  const [menu, setMenu] = useState<Open | null>(null), [spot, setSpot] = useState({ left: 0, top: 0 }), box = useRef<HTMLDivElement>(null);
  showMenu = setMenu;
  const { tab, place, expanded } = useApp();
  useEffect(() => setMenu(null), [tab, place, expanded]);
  const close = useCallback((run?: () => void) => { setMenu((old) => { old?.from?.focus({ preventScroll: true }); return null; }); run?.(); }, []);
  useLayoutEffect(() => {
    if (!menu || !box.current) return;
    const { offsetWidth: w, offsetHeight: h } = box.current;
    const left = menu.right !== undefined && menu.x + w > innerWidth - 12 ? menu.right - w : menu.x;
    setSpot({ left: Math.max(10, Math.min(left, innerWidth - w - 10)), top: menu.y + h > innerHeight - 10 ? Math.max(10, innerHeight - h - 10) : menu.y });
    box.current.focus();
  }, [menu]);
  if (!menu) return null;
  const move = (by: number) => {
    const all = [...box.current!.querySelectorAll<HTMLElement>("button:not(:disabled)")];
    all[(all.indexOf(document.activeElement as HTMLElement) + by + all.length) % all.length]?.focus();
  };
  return createPortal(
    <div className="menu-back" onPointerDown={(event) => { if (event.target === event.currentTarget) close(); }} onContextMenu={(event) => { event.preventDefault(); close(); }}>
      <div ref={box} className="menu" role="menu" tabIndex={-1} style={spot} onKeyDown={(event) => {
        if (event.key === "Escape") { event.stopPropagation(); close(); } else if (event.key === "ArrowDown") move(1); else if (event.key === "ArrowUp") move(document.activeElement === box.current ? 0 : -1); else return;
        event.preventDefault();
      }}>
        <Glass thick radius={14} tint="rgba(38,25,33,0.66)" blur={14}>
          {menu.items.map((item, i) => item === "line" ? <hr key={i} /> : (
            <button key={i} type="button" role="menuitem" className={item.danger ? "danger" : ""} disabled={item.disabled} onClick={() => close(item.run)}
              onPointerEnter={(event) => event.currentTarget.focus({ preventScroll: true })}>
              <span className="tick">{item.checked && <Icon name="check" size={14} weight={2.6} />}</span>{item.label}{item.icon && <Icon name={item.icon} size={15} />}
            </button>
          ))}
        </Glass>
      </div>
    </div>, document.body);
}

// ---- Rows and their controls

export const HeartButton = memo(function HeartButton({ track, small, size = 40 }: { track: Track; small?: boolean; size?: number }) {
  const liked = useApp().liked(track), label = liked ? "Remove from Favourites" : "Add to Favourites";
  return (
    <Button key={String(liked)} className={"icon heart" + (liked ? " liked" : "")} style={{ width: size }} aria-label={label} aria-pressed={liked} title={label} onClick={() => app.heart(track)}>
      <Icon name={liked ? "heartFilled" : "heart"} size={small ? 15.5 : 16} weight={2} />
    </Button>
  );
});

/** The thumb beside a song that you don't want to hear again. */
export const DislikeButton = memo(function DislikeButton({ track, size = 40 }: { track: Track; size?: number }) {
  useApp();
  const on = dislikes.has(track.key), label = on ? "Allow this song again" : "Dislike";
  if (track.video?.podcast) return null;
  return (
    <Button className={"icon thumb" + (on ? " on" : "")} style={{ width: size }} aria-label={label} aria-pressed={on} title={label} onClick={() => (on ? app.allow(track.key) : app.dislike(track))}>
      <Icon name={on ? "dislikeFilled" : "dislike"} size={15.5} weight={2} />
    </Button>
  );
});
export const dislikeActions = (track: Track): Item[] => track.video?.podcast ? [] : [
  dislikes.has(track.key) ? { label: "Allow this song again", icon: "allow", run: () => app.allow(track.key) } : { label: "Dislike", icon: "dislike", run: () => app.dislike(track) },
  dislikes.named(track.artist) && { label: `Never suggest ${track.artist}`, icon: "never", run: () => app.turnOff(track) },
];

export const songActions = (track: Track): Item[] => [
  app.online && !!(track.video || track.remote) && { label: "Add to home queue", icon: "speakers", run: () => void app.addToRoom([track]) },
  app.online && !!(track.video || track.remote) && { label: "Play next at home", icon: "speakers", run: () => void app.addToRoom([track], true) },
  !app.shared && app.playable(track) && !!app.current && { label: "Play Next", icon: "next", run: () => app.enqueue(track, true) },
  !app.shared && app.playable(track) && !!app.current && { label: "Add to End", icon: "queue", run: () => app.enqueue(track, false) },
  { label: "Add to Playlist", icon: "playlist", run: () => app.open({ kind: "choose", song: track }) },
  !!track.video && { label: "Open in YouTube Music", icon: "share", run: () => void system.share(track.video!.id) },
  ...dislikeActions(track),
];

/** Songs can be dropped on a playlist at the left. */
export const carried = "application/x-musyca-song";
const carry = (song: Track) => (event: DragEvent<HTMLElement>) => {
  event.dataTransfer.setData(carried, JSON.stringify(song));
  event.dataTransfer.effectAllowed = "copy";
  const sleeve = event.currentTarget.querySelector(".sleeve");
  if (sleeve) event.dataTransfer.setDragImage(sleeve, 21, 21);
};

export function Row({ song, onPlay, trailing, thumb, menu, note }: { song: Track; onPlay: () => void; trailing?: ReactNode; thumb?: boolean; menu: () => Item[]; note?: ReactNode }) {
  const current = app.current?.key === song.key;
  return (
    <div className={"row" + (current ? " current" : "")} draggable onDragStart={carry(song)} onContextMenu={contextMenu(menu)}>
      <div className="line">
        <Button className="song" onClick={onPlay}>
          <span className="sleeve"><Cover track={song} size={42} />{current && <span className="now"><Icon name={app.playing ? "wave" : "pause"} size={19} weight={2.6} /></span>}</span>
          <span className="names">
            <b>{song.title}</b>
            <small>{song.saved && app.home && <Icon name="savedFilled" size={11} />}{song.artist}</small>
          </span>
        </Button>
        {song.seconds > 0 && <time>{stamp(song.seconds)}</time>}
        {trailing}
        <HeartButton track={song} />
        {thumb && <DislikeButton track={song} size={34} />}
        <MenuButton className="icon more" aria-label={"More options for " + song.title} items={menu}><Icon name="more" size={17} /></MenuButton>
      </div>
      {note}
    </div>
  );
}

export const Title = ({ children, actions }: { children: ReactNode; actions?: ReactNode }) => <header className="title"><h1>{children}</h1>{actions}</header>;

export function PlayActions({ songs, start }: { songs: Track[]; start: (song: Track, songs: Track[]) => void }) {
  return (
    <div className="play-actions">
      <Button className="pill pink" onClick={() => songs[0] && start(songs[0], songs)}><Icon name="play" size={14} />Play</Button>
      <Button className="pill" onClick={() => { const mixed = shuffled(songs); if (mixed[0]) start(mixed[0], mixed); }}><Icon name="shuffle" size={16} weight={2.4} />Shuffle</Button>
    </div>
  );
}

export function SearchBox({ value, hint, onChange, onSubmit, focus }: { value: string; hint: string; onChange: (value: string) => void; onSubmit?: () => void; focus?: boolean }) {
  return (
    <label className="search">
      <Icon name="search" size={16} weight={2.2} />
      <input value={value} placeholder={hint} aria-label={hint} autoFocus={focus} spellCheck={false} onChange={(event) => onChange(event.target.value)}
        onKeyDown={(event) => { if (event.key === "Enter") onSubmit?.(); else if (event.key === "Escape" && value) { event.stopPropagation(); onChange(""); } }} />
      {value && <Button aria-label="Clear" onClick={() => onChange("")}><Icon name="closeFilled" size={17} /></Button>}
    </label>
  );
}

export const Empty = ({ icon, title, children, action }: { icon: IconName; title: string; children?: ReactNode; action?: ReactNode }) => (
  <div className="empty"><Icon name={icon} size={40} weight={1.7} /><h3>{title}</h3>{children && <p>{children}</p>}{action}</div>
);
export const Spinner = ({ label }: { label?: string }) => <span className="spinner" role="status"><i />{label}</span>;

export function Slider({ value, label, onChange }: { value: number; label: string; onChange: (value: number, done: boolean) => void }) {
  const [held, setHeld] = useState<number | null>(null), shown = held ?? value;
  const end = () => { if (held !== null) { onChange(held, true); setHeld(null); } };
  return (
    <input type="range" className="slider" min={0} max={1} step={0.01} value={shown} aria-label={label} style={{ "--part": shown } as CSSProperties}
      onChange={(event) => { const next = Number(event.target.value); setHeld(next); onChange(next, false); }} onPointerUp={end} onKeyUp={end} onBlur={end} />
  );
}

// ---- Sheets

/** `frame` puts the whole content on something else than the plain sheet. */
export function SheetFrame({ title, label = title, children, action, frame, onClose = () => app.open(null), className = "" }:
  { title?: string; label?: string; children: ReactNode; action?: ReactNode; frame?: (content: ReactNode) => ReactNode; onClose?: () => void; className?: string }) {
  const box = useRef<HTMLDivElement>(null);
  useEffect(() => {
    const before = document.activeElement as HTMLElement | null;
    if (!box.current?.contains(before)) box.current?.focus();
    return () => before?.focus?.({ preventScroll: true });
  }, []);
  return (
    <div className="sheet-back" onPointerDown={(event) => { if (event.target === event.currentTarget) onClose(); }}>
      <div ref={box} tabIndex={-1} role="dialog" aria-modal aria-label={label} className={"sheet " + className} onKeyDown={(event) => { if (event.key === "Escape") { event.stopPropagation(); onClose(); } }}>
        {frame ? frame(children) : <>{title && <header><Button className="text" onClick={onClose}>Close</Button><h2>{title}</h2><span>{action}</span></header>}
        <div className="scroll">{children}</div></>}
      </div>
    </div>
  );
}
