import { useEffect, useRef, useState } from "react";
import { app, useApp } from "../app";
import { anchors, continuation, rank, stations, taste, why, type Suggestion } from "../discover";
import { Icon } from "../icons";
import type { Track, Video } from "../model";
import { Button, Empty, GlassIcon, MenuButton, PlayActions, Row, songActions, Spinner, Title, Wash } from "../parts";

const heartVideos = () => app.favourites.flatMap((it) => (it.video && !it.video.podcast ? it.video : []));
const lists = () => app.playlists.filter((list) => list.tracks.some((it) => it.video && !it.video.podcast && !list.picks.includes(it.key)));

/** One mix. It grows when its page is scrolled to the end, or when the music that came from it runs out,
 * whether its page is open or not. */
class Feed {
  picks: Suggestion[] = [];
  problem: string | null = null;
  private reserve: Suggestion[] = [];
  private used = new Set<string>();
  private growing: Promise<Track[]> | null = null;
  constructor(readonly key: string, private from: string, private newOnly: boolean, private focus: Video | null) {}
  get loading() { return !!this.growing; }

  /** The next songs, which are at the end of the page as well by then. */
  more(): Promise<Track[]> {
    if (this.growing || !this.key) return this.growing ?? Promise.resolve([]);
    this.growing = this.find().catch(() => []).finally(() => { this.growing = null; app.emit(); });
    app.emit();
    return this.growing;
  }
  private async find(): Promise<Track[]> {
    const { from, focus, newOnly } = this, all = from === "all", previous = new Set(this.picks.slice(-30).map((pick) => pick.track.key));
    const groups = lists().filter((it) => all || it.id === from).map((list) => list.tracks.filter((it) => !list.picks.includes(it.key)).flatMap((it) => it.video ?? []));
    const base = anchors(all || from === "hearts" ? heartVideos() : [], groups, focus);
    const known = [...app.favourites, ...app.recent, ...app.tracks, ...app.playlists.flatMap((list) => list.tracks)], skip = new Set([...app.hidden, ...known.map((it) => it.key)]);
    let batch = this.reserve.filter((pick) => !skip.has(pick.track.key)), sources: Video[] = [], problem: string | null = null;
    // One more round of radio if the first only brings back songs already here.
    for (let i = 0; i < 2 && !batch.length; i++) {
      const found = await stations(continuation(base, this.picks, app.hidden, this.used));
      if (!found.length) { problem = "Can’t reach the music catalogue. Your mix is still here."; break; }
      sources = [...sources, ...found.map(([seed]) => seed)];
      sources.forEach((seed) => this.used.add(seed.id));
      batch = rank(found, { known, hidden: app.hidden, newOnly, previous, focus: focus?.id, history: this.picks });
      if (!this.picks.length) break;
    }
    const next = batch.slice(0, 15);
    this.reserve = batch.slice(15);
    this.picks = [...this.picks, ...next];
    this.problem = problem ?? (next.length ? null : "No fresh matches right now. Try a different mix or refresh.");
    if (next.length) taste.presented(next, sources);
    return next.map((pick) => pick.track);
  }
}
/** The mix stays as it was when you come back to it. */
let feed = new Feed("", "", false, null), choice = "all", focus: Video | null = null, round = 0;

export function Discover() {
  const { settings, hidden } = useApp(), [, draw] = useState(0), foot = useRef<HTMLDivElement>(null);
  const redraw = () => draw((it) => it + 1);
  const options = [["all", "For You"], ...(heartVideos().length ? [["hearts", "Favourites"]] : []), ...lists().map((list) => [list.id, list.name])];
  const active = options.some(([id]) => id === choice) ? choice : "all", ready = options.length > 1;
  const key = `${active}/${settings.newArtists}/${round}`;
  if (ready && feed.key !== key) feed = new Feed(key, active, settings.newArtists, focus);
  const mine = feed, { loading } = mine;
  const shown = mine.picks.filter((pick) => !hidden.has(pick.track.key)), songs = shown.map((pick) => pick.track), first = songs.slice(0, 15);

  useEffect(() => { if (ready && !mine.picks.length) void mine.more(); }, [mine, ready]);
  useEffect(() => {
    if (!settings.continuous || !foot.current || !shown.length) return;
    const watch = new IntersectionObserver(([it]) => { if (it.isIntersecting && !mine.problem) void mine.more(); }, { root: foot.current.closest(".scroll"), rootMargin: "550px" });
    watch.observe(foot.current);
    return () => watch.disconnect();
  }, [mine, shown.length, settings.continuous]);

  const again = (change?: () => void) => { change?.(); round++; redraw(); };
  const play = (song: Track, from: Track[]) => void app.play(song, from.slice(Math.max(0, from.indexOf(song))), true, () => (app.settings.continuous ? mine.more() : Promise.resolve([])));
  return (
    <div className="page">
      <Wash track={songs[0]} />
      <div className="scroll">
        <Title actions={ready && <>
          <GlassIcon icon="refresh" label="Refresh mix" disabled={loading} onClick={() => again()} />
          <MenuButton className={"round big" + (settings.newArtists ? " pink" : "")} aria-label="Tune mix" items={() => [
            { label: "Continuous feed", checked: settings.continuous, run: () => app.change("continuous", !settings.continuous) },
            { label: "New artists only", checked: settings.newArtists, run: () => app.change("newArtists", !settings.newArtists) }, "line",
            { label: "Reset what Discover learned", icon: "refresh", run: () => again(() => { taste.reset(); focus = null; }) },
            hidden.size > 0 && { label: "Restore hidden songs", run: () => again(() => app.unhide()) },
          ]}><Icon name="sliders" size={19} /></MenuButton>
        </>}>Discover</Title>
        {!ready ? <Empty icon="heart" title="What do you love?" action={<Button className="pill pink" onClick={() => app.go("search")}>Find music</Button>}>
          Heart a song in Search or add it to a playlist. Discover uses those songs to find music for you.
        </Empty> : <>
          <div className="chips" role="tablist">{options.map(([id, name]) => <Button key={id} role="tab" aria-selected={id === active} onClick={() => again(() => { choice = id; focus = null; })}>{name}</Button>)}</div>
          {focus && <Button className="text focus" onClick={() => again(() => { focus = null; })}><Icon name="closeFilled" size={15} />More like {focus.title}</Button>}
          <div className="heading"><h2>{settings.newArtists ? "New artists" : "Your discovery mix"}</h2>
            {songs.length > 0 && !loading && <Button className="text" onClick={() => app.open({ kind: "new", songs: first })}><Icon name="addFilled" size={16} />Save mix</Button>}</div>
          {!songs.length ? (loading || !mine.problem ? <p className="waiting"><Spinner label="Finding songs…" /></p>
            : <Empty icon="queue" title="Try another mix" action={<Button className="pill" onClick={() => again()}>Refresh</Button>}>{mine.problem ?? "Try another playlist or heart more songs to widen your mix."}</Empty>) : <>
            <p className="hint">{settings.continuous ? "Keep scrolling, or just keep listening. Saving keeps the first 15." : "Choose More like this in ••• to tune your next picks."}</p>
            <PlayActions songs={songs} start={play} />
            <div className="rows">{shown.map((pick) => <Row key={pick.track.key} song={pick.track} onPlay={() => play(pick.track, songs)} note={<p className="why"><Icon name="sparkles" size={12} />{why(pick)}</p>} menu={() => [
              ...songActions(pick.track), "line",
              { label: "More like this", icon: "wave", run: () => again(() => { taste.learn(pick.track, "more"); focus = pick.track.video!; }) },
              { label: "Not for me", icon: "less", run: () => app.hide(pick.track) },
            ]} />)}</div>
            <div className="foot" ref={foot}>
              {mine.problem && <p>{mine.problem}</p>}
              {loading ? <Spinner label="Finding more matches…" /> : (!settings.continuous || mine.problem) && <Button className="pill full" onClick={() => void mine.more()}><Icon name="refresh" size={15} weight={2.4} />{mine.problem ? "Try again" : "Load more"}</Button>}
            </div>
          </>}
        </>}
      </div>
    </div>
  );
}
