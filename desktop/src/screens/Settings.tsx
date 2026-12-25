import { useEffect, useLayoutEffect, useRef, useState, type ReactNode } from "react";
import shape from "../../../branding/shape.json";
import { app, useApp, type Settings as Choices } from "../app";
import { dislikes } from "../dislikes";
import { Icon, type IconName } from "../icons";
import { countText, reason, system } from "../model";
import { Button, Cover, Glass, Segments, SheetFrame, Slider, Spinner } from "../parts";

type Section = "look" | "sound" | "tv" | "home" | "library" | "keys" | "about";
const sections: { id: Section; label: string; icon: IconName; colour: string }[] = [
  { id: "look", label: "Look", icon: "palette", colour: "#ff2d6b" }, { id: "sound", label: "Sound and lyrics", icon: "loud", colour: "#ff9500" },
  { id: "tv", label: "TV", icon: "tv", colour: "#5e5ce6" }, { id: "home", label: "Home", icon: "speakers", colour: "#2fb6a8" }, { id: "library", label: "Library", icon: "disk", colour: "#0a84ff" },
  { id: "keys", label: "Shortcuts", icon: "keys", colour: "#8e8e93" }, { id: "about", label: "About", icon: "info", colour: "#af52de" },
];
let last: Section = "look";

const Badge = ({ icon, colour }: { icon: IconName; colour: string }) => <i className="badge" style={{ background: `linear-gradient(color-mix(in srgb, ${colour}, white 18%), ${colour})` }}><Icon name={icon} size={15} weight={2.4} /></i>;
const Link = ({ to, children }: { to: string; children: string }) => <a href={to} target="_blank" rel="noreferrer">{children}</a>;

function Line({ label, detail, children }: { label: string; detail?: ReactNode; children?: ReactNode }) {
  return <div className="setting"><span className="names"><b>{label}</b>{detail && <small>{detail}</small>}</span>{children}</div>;
}
type Switches = { [K in keyof Choices]: Choices[K] extends boolean ? K : never }[keyof Choices];
function Toggle({ label, detail, name }: { label: string; detail?: string; name: Switches }) {
  const { settings } = useApp();
  return <label className="setting"><span className="names"><b>{label}</b>{detail && <small>{detail}</small>}</span><input type="checkbox" role="switch" checked={settings[name]} onChange={(event) => app.change(name, event.target.checked)} /></label>;
}

/** The window in miniature, with the colours it has now. */
function Miniature({ queue }: { queue: boolean }) {
  return <span className={"mini" + (queue ? " two" : "")} aria-hidden><i className="mini-tabs" /><i className="mini-list">{[0, 1, 2, 3].map((it) => <u key={it} />)}</i><i className="mini-next">{[0, 1, 2].map((it) => <u key={it} />)}</i><i className="mini-bar" /></span>;
}

function Look() {
  const { settings } = useApp();
  return <>
    <h3>Window</h3>
    <div className="choices" role="radiogroup" aria-label="Window">
      {([[true, "Music and queue"], [false, "Music only"]] as const).map(([queue, label]) => (
        <Button key={label} role="radio" aria-checked={settings.showQueue === queue} className="choice" onClick={() => app.change("showQueue", queue)}><Miniature queue={queue} /><b>{label}</b></Button>
      ))}
    </div>
    <h3>Glass</h3>
    <Segments className="wide-switch" radius={20} value={settings.glass} onChange={(value) => app.change("glass", value)} options={[{ id: "clear", label: "Clear" }, { id: "frosted", label: "Frosted" }, { id: "solid", label: "Solid" }]} />
    <p className="note">{{ clear: "Bends the light at its edges, like the real thing.", frosted: "Softer, and lighter work for the graphics chip.", solid: "No see-through panes. The easiest to read, and the fastest on older computers." }[settings.glass]}</p>
    <section className="panel">
      <Toggle name="colours" label="Colours from the cover" detail="The window takes on the colours of the song’s picture" />
      <Line label="Launch animation" detail="The groove that opens Musyca"><Button className="pill slim" onClick={() => app.replay()}><Icon name="play" size={12} />Watch it</Button></Line>
    </section>
  </>;
}

/** What was disliked, and the way back. */
function Disliked() {
  const [open, setOpen] = useState(false), { songs, artists } = (useApp(), dislikes);
  const said = [songs.length > 0 && countText(songs.length), artists.length > 0 && countText(artists.length, "artist")].filter(Boolean).join(" and ");
  return <>
    <Line label="Disliked" detail={said || "Nothing yet. Use the thumb beside a song"}>{said && <Button className="pill slim" aria-expanded={open} onClick={() => setOpen(!open)}>{open ? "Hide" : "Show"}</Button>}</Line>
    {open && artists.map((name) => <Line key={name} label={name} detail="Artist"><Button className="pill slim" onClick={() => app.turnOn(name)}>Allow</Button></Line>)}
    {open && songs.slice(0, 60).map((it) => <Line key={it.key} label={it.title} detail={it.artist}><Button className="pill slim" onClick={() => app.allow(it.key)}>Allow</Button></Line>)}
  </>;
}

function Sound() {
  const { settings, volume, shared, home } = useApp();
  return <>
    <h3>Sound</h3>
    <section className="panel">
      <Line label={shared ? `${home!.name} volume` : "Volume"}><span className="level"><Icon name="quiet" size={16} /><Slider label="Volume" value={volume} onChange={(value, done) => app.setVolume(value, done)} /><Icon name="loud" size={17} /></span></Line>
      <Toggle name="launchSound" label="Launch sound" detail="A soft chime when Musyca opens" />
    </section>
    <h3>Lyrics</h3>
    <div className={"sample " + settings.lyricsSize} aria-hidden><span>Leave the porch</span> <em>light on</em></div>
    <Segments className="wide-switch" radius={20} value={settings.lyricsSize} onChange={(value) => app.change("lyricsSize", value)} options={[{ id: "small", label: "Small" }, { id: "medium", label: "Medium" }, { id: "large", label: "Large" }]} />
    <section className="panel">
      <Toggle name="lyricsOnline" label="Look for lyrics online" detail="Sends the song’s title and artist to LRCLIB, and nothing else" />
    </section>
    <h3>Search</h3>
    <section className="panel"><Toggle name="podcasts" label="Podcasts" detail="Search also finds shows and episodes" /></section>
    <h3>Discover</h3>
    <section className="panel"><Toggle name="continuous" label="Keep the music coming" detail="Adds new songs as you get to the end of the mix" /><Disliked /></section>
  </>;
}

const ways = { cast: "Google Cast", dial: "YouTube on the TV", code: "Linked with a code" };
function Television() {
  const { tv, tvs, linked, looking, reaching } = useApp(), [code, setCode] = useState(""), [trying, setTrying] = useState(false), [fault, setFault] = useState("");
  useEffect(() => { void app.findTVs(); }, []);
  const link = async () => {
    setTrying(true);
    setFault("");
    try { await app.linkTV(code); setCode(""); } catch (error) { setFault(reason(error)); }
    setTrying(false);
  };
  const all = [...tvs, ...linked, ...(tv && ![...tvs, ...linked].some((it) => it.id === tv.id) ? [tv] : [])];
  return <>
    <h3>Play on a TV</h3>
    <section className="panel">
      {all.map((it) => <div className="setting tv" key={it.id}>
        <Button className="reach" disabled={!!reaching || tv?.id === it.id} onClick={() => void app.connectTV(it)}><Badge icon="tv" colour="#5e5ce6" /><span className="names"><b>{it.name}</b><small>{tv?.id === it.id ? "Playing here" : reaching === it.id ? "Connecting…" : ways[it.kind]}</small></span>{tv?.id === it.id && <Icon name="check" size={17} weight={2.6} />}</Button>
        {tv?.id === it.id ? <Button className="pill slim" onClick={() => app.leaveTV()}>Disconnect</Button>
          : reaching === it.id ? <Spinner /> : it.kind === "code" && <Button className="icon" aria-label={`Remove ${it.name}`} title="Remove" onClick={() => app.forgetTV(it)}><Icon name="bin" size={15} /></Button>}
      </div>)}
      <div className="setting">{looking ? <Spinner label="Looking for TVs…" /> : <><span className="names"><small>{tvs.length ? "Only TVs in this Wi-Fi are listed" : "No TV found in this Wi-Fi"}</small></span><Button className="pill slim" onClick={() => void app.findTVs()}><Icon name="refresh" size={12} weight={2.6} />Look again</Button></>}</div>
    </section>
    <h3>Link with TV code</h3>
    <form className="join" onSubmit={(event) => { event.preventDefault(); void link(); }}>
      <input inputMode="numeric" placeholder="Code on the TV" aria-label="TV code" autoComplete="off" value={code} onChange={(event) => setCode(event.target.value)} />
      <button type="submit" className="press pill pink" disabled={trying || code.replace(/\D/g, "").length < 10}>{trying ? "Linking…" : "Link"}</button>
    </form>
    {fault && <p className="failure" role="alert">{fault}</p>}
    <p className="note">On the TV, open YouTube, then Settings, then Link with TV code. This works with any smart TV, console or TV stick.</p>
    <p className="note">The video plays in the TV’s own YouTube app, with whatever ads YouTube shows there. Songs from your own files stay here.</p>
  </>;
}

function Home() {
  const { home, homes, joining, online: near, room, current, shared, route, device, roomBusy } = useApp(), [code, setCode] = useState(""), [trying, setTrying] = useState(false), [fault, setFault] = useState("");
  const pair = async () => {
    setTrying(true);
    setFault("");
    try { await app.pair(code); setCode(""); } catch (error) { setFault(String((error as Error).message).replace(/^.*?Error: /, "")); }
    setTrying(false);
  };
  const around = homes.length > 0 && <section className="panel homes">{homes.map((it) => (
    <Line key={it.id} label={it.name} detail={it.open ? "In this network. Share its queue and speakers" : "In this network. Needs its setup code"}>
      {it.open && <Button className="pill pink slim" disabled={!!joining} onClick={() => void app.join(it)}>{joining === it.id ? "Joining…" : "Join"}</Button>}
    </Line>))}</section>;
  if (!home) return <>
    {around}
    <div className="hero"><i><Icon name="speakers" size={34} /></i><h2>One queue for the whole house</h2><p>Musyca works on its own. If you like, run Musyca Home on a computer that stays on, and everyone at home can add songs and hear them on the same speakers.</p></div>
    <form className="join" onSubmit={(event) => { event.preventDefault(); void pair(); }}>
      <input type="password" placeholder="Setup code" aria-label="Setup code" autoComplete="off" value={code} onChange={(event) => setCode(event.target.value)} />
      <button type="submit" className="press pill pink" disabled={trying || !code.trim()}>{trying ? "Connecting…" : "Connect"}</button>
    </form>
    {fault && <p className="failure" role="alert">{fault}</p>}
    <p className="note">Musyca Home prints the code. Favourites and playlists are then shared with that home. <Link to="https://github.com/lucaperullo/musyca/tree/main/home">How to set it up</Link></p>
  </>;
  return <>
    <section className="panel home">
      <div className="who">{shared ? <Cover track={current!} size={58} radius={13} /> : <i className="speaker"><Icon name="speakers" size={26} /></i>}
        <span className="names"><em className={near ? "on" : ""}>{near ? home.name : "Server offline"}</em><b>{shared ? current!.title : near ? "Ready to play" : "Connect at home"}</b><small>{shared ? current!.artist : "Home audio"}</small></span>
        {shared && <Button className="round big" disabled={roomBusy} aria-label="Play or pause at home" onClick={() => app.toggle()}><Icon name={app.playing ? "pause" : "play"} size={18} /></Button>}</div>
      {near && room && <div className="level"><Icon name="quiet" size={16} /><Slider label="Home volume" value={room.gain} onChange={(gain, done) => { if (done) void app.control("setGain", { gain }); }} /><Icon name="loud" size={17} /><small>{Math.round(room.gain * 100)}%</small></div>}
    </section>
    <h3>Play on</h3>
    <Segments className="wide-switch" radius={20} value={route} onChange={(id) => app.select(id)} options={[{ id: "automatic", label: "Automatic" }, { id: "home", label: "Home" }, { id: "here", label: `This ${device}` }]} />
    <p className="note">Automatic plays at home while the server is near, and here when it isn’t. After half an hour of silence here, new music goes home again.</p>
    <section className="panel">
      <Toggle name="sharedNotices" label="Tell me when someone adds a song" />
      <Toggle name="sharePlaylists" label="Show my playlists to everyone here" detail="They can play them, not change them" />
      <Line label={home.name} detail={home.host}><Button className="pill slim" onClick={() => app.open({ kind: "ask", back: { kind: "settings" }, title: `Forget ${home.name}? Its songs leave your library. Songs saved here stay.`, action: "Forget", run: () => void app.unpair() })}>Forget</Button></Line>
    </section>
  </>;
}

function Library() {
  const { tracks, favourites, playlists, recent, device, busy } = useApp(), saved = tracks.filter((it) => it.saved), minutes = Math.round(saved.reduce((sum, it) => sum + it.seconds, 0) / 60);
  return <>
    <h3>On this {device}</h3>
    <div className="counts">{([[saved.length, "songs"], [favourites.length, "favourites"], [playlists.length, "playlists"], [minutes < 600 ? minutes : Math.round(minutes / 60), minutes < 600 ? "minutes" : "hours"]] as const).map(([count, label]) => <span key={label}><b>{count}</b><small>{label}</small></span>)}</div>
    <section className="panel">
      <Line label="Add music" detail="Files or whole folders. Musyca keeps its own copy"><Button className="pill slim" disabled={!!busy} onClick={() => void app.import()}>{busy ? "Adding…" : "Choose"}</Button></Line>
      <Line label="Listening history" detail={recent.length ? `${countText(recent.length)}, kept only here` : "Nothing yet"}><Button className="pill slim" disabled={!recent.length} onClick={() => app.open({ kind: "ask", back: { kind: "settings" }, title: "Clear your listening history? Your songs and favourites stay.", action: "Clear", run: () => app.clearHistory() })}>Clear</Button></Line>
    </section>
    <p className="note">Your library and history stay on this {device}. Discover asks YouTube Music for songs like the ones you love.</p>
  </>;
}

function Keys() {
  const main = app.platform === "darwin" ? "⌘" : "Ctrl";
  const list: [string, string[]][] = [["Play or pause", ["Space"]], ["Next song", [main, "→"]], ["Previous song", [main, "←"]], ["Now Playing", [main, "L"]], ["Library, Discover, Favourites, Search", [main, "1 – 4"]], ["Find a song", [main, "F"]], ["Settings", [main, ","]], ["Close", ["Esc"]]];
  return <><h3>Shortcuts</h3><section className="panel">{list.map(([what, keys]) => <div className="setting" key={what}><b>{what}</b><span className="caps">{keys.map((it) => <kbd key={it}>{it}</kbd>)}</span></div>)}</section>
    <p className="note">The play, next and previous keys of your keyboard work too, even when Musyca is in the background.</p></>;
}

/** The groove from the launch, drawn again each time you point at it. */
function Mark() {
  const { left, right, crown, foot, turn, pitch, line } = shape, arch = crown + turn, bowl = foot - turn;
  return (
    <svg className="mark" viewBox="140 246 744 532" fill="none" strokeWidth={line} strokeLinecap="round" stroke="url(#groove)" aria-hidden>
      <defs><linearGradient id="groove" gradientUnits="userSpaceOnUse" x1={left} y1={crown} x2={right} y2={foot}><stop stopColor="#ffa24f" /><stop offset=".5" stopColor="#ff2f5b" /><stop offset="1" stopColor="#c0148f" /></linearGradient></defs>
      {[pitch, 0, -pitch].map((by) => {
        const x = 512 - 3 * turn, up = turn + by, down = turn - by;
        return <path key={by} pathLength={1} d={`M${x - by} ${foot}V${arch}a${up} ${up} 0 0 1 ${2 * up} 0V${bowl}a${down} ${down} 0 0 0 ${2 * down} 0V${arch}a${up} ${up} 0 0 1 ${2 * up} 0V${foot}`} />;
      })}
    </svg>
  );
}

/** What is new, and whether Musyca looks for it by itself. */
function Newer() {
  const { updates, updating, updatePart, updateLost, updateLooked } = useApp(), found = updates?.found;
  if (!updates) return null;
  const go = updating === "ready" ? <Button className="pill pink slim" onClick={() => void app.installUpdate()}>Restart</Button>
    : <Button className="pill pink slim" disabled={!!updating} onClick={() => void app.fetchUpdate()}>{updating === "fetching" ? `${updatePart} %` : updating === "installing" ? "Installing…" : <><Icon name="download" size={14} weight={2.4} />Update</>}</Button>;
  const how = updating === "ready" ? "It’s fetched and checked. Musyca closes and opens again." + (updates.kind === "deb" ? " Your system asks for your password." : "")
    : updates.kind === "page" ? "On the page of this version" : `${Math.max(1, Math.round((found?.size ?? 0) / 1e6))} MB`;
  return <section className="panel newer">
    {found ? <>
      <Line label={`Musyca ${found.version} is here`} detail={how}>{go}</Line>
      <Line label="What’s new" detail="On the page of this version"><Button className="pill slim" onClick={() => void system.updatePage()}>Read</Button></Line>
    </> : <Line label={updating === "looking" ? "Looking for a new version…" : updateLost ? "Couldn’t look for a new version" : updateLooked ? "This is the newest version" : "New versions"} detail={updateLost && !updating ? "Check your connection and try again." : undefined}>
      {updating === "looking" ? <Spinner /> : <Button className="pill slim" onClick={() => void app.lookForUpdate(true)}><Icon name="refresh" size={12} weight={2.6} />Look now</Button>}</Line>}
    <Toggle name="updates" label="Look by itself" detail="Asks GitHub once a day" />
  </section>;
}

const About = () => <div className="about">
  <Button className="mark-button" aria-label="Watch the launch animation" onClick={() => app.replay()}><Mark /></Button>
  <h2>Musyca</h2><p className="version">Version {__VERSION__}</p>
  <nav><Link to="https://github.com/lucaperullo/musyca">Source code</Link><Link to="https://github.com/lucaperullo/musyca/blob/main/NOTICE.md">Licences</Link><Link to="https://github.com/lucaperullo/musyca/blob/main/TERMS.md">Terms and privacy</Link></nav>
  <Newer />
  <p>Free software under the GNU General Public License, version 3. Playback is built on <Link to="https://github.com/ymusic-io/YMusicV4">YMusic V4</Link> by the YMusic authors, and the glass is <Link to="https://github.com/lucaperullo/simple-liquid-glass">simple-liquid-glass</Link>.</p>
  <p>Musyca is not made or approved by YouTube or Google. Songs from Search are streamed from YouTube as a guest, and <Link to="https://www.youtube.com/terms">YouTube’s terms</Link> apply to you when you use it.</p>
</div>;

const pages: Record<Section, () => ReactNode> = { look: Look, sound: Sound, tv: Television, home: Home, library: Library, keys: Keys, about: About };

export function Settings({ at: first }: { at?: string }) {
  const [section, setSection] = useState<Section>((first as Section) ?? last), [mark, setMark] = useState({ top: 0, height: 0 }), menu = useRef<HTMLElement>(null), Page = pages[section], at = sections.findIndex((it) => it.id === section);
  useLayoutEffect(() => { const chosen = menu.current!.querySelector<HTMLElement>("[aria-current]")!; setMark({ top: chosen.offsetTop, height: chosen.offsetHeight }); }, [section]);
  const go = (id: Section) => { last = id; setSection(id); };
  return (
    <SheetFrame className="settings" label="Settings" frame={(content) => <Glass radius={30} thick tint="rgba(24,15,21,0.6)" blur={17} className="settings-in">{content}</Glass>}>
      <nav ref={menu} onKeyDown={(event) => {
        const by = event.key === "ArrowDown" ? 1 : event.key === "ArrowUp" ? -1 : 0;
        if (by) { event.preventDefault(); const next = sections[(at + by + sections.length) % sections.length]; go(next.id); menu.current?.querySelectorAll("button")[sections.indexOf(next)]?.focus(); }
      }}>
        <h1>Settings</h1>
        <i className="here" style={{ transform: `translateY(${mark.top}px)`, height: mark.height }} />
        {sections.map(({ id, label, icon, colour }) => <button key={id} type="button" aria-current={id === section || undefined} tabIndex={id === section ? 0 : -1} onClick={() => go(id)}><Badge icon={icon} colour={colour} />{label}</button>)}
      </nav>
      <div className="scroll"><div className="settings-page" key={section}><Page /></div></div>
      <Button className="round" aria-label="Done" title="Done" onClick={() => app.open(null)}><Icon name="close" size={16} weight={2.6} /></Button>
    </SheetFrame>
  );
}
