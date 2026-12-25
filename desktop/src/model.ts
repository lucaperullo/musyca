/** What Musyca knows about a song, a playlist and a home, and the calls into the system side. */

export type Video = { id: string; title: string; artist: string; art?: string; length: string; podcast?: boolean };
export type Show = { id: string; name: string; by: string; art?: string };
export type Episodes = { name: string; by: string; art?: string; episodes: (Video & { date?: string })[]; more: string | null };
/** A TV, found in the network or linked with its code. */
export type TV = { id: string; name: string; kind: "cast" | "dial" | "code"; screen?: string };
/** What changed on the TV. */
export type TVEvent = { video?: string; position?: number; duration?: number; playing?: boolean; loading?: boolean; advert?: boolean; ended?: boolean; volume?: number; gone?: boolean };

export type Track = {
  key: string;
  title: string;
  artist: string;
  ext: string;
  seconds: number;
  saved?: boolean;
  /** The file came with its own picture. */
  cover?: boolean;
  remote?: string | null;
  video?: Video | null;
};

export type Playlist = { id: string; name: string; detail: string; tracks: Track[]; picks: string[] };
/** Someone else at home, with their playlists and the mixes made for them. */
export type Housemate = { name: string; lists: Playlist[]; mixes: Playlist[] };
/** `members` is missing when nothing is new. */
export type House = { version: string; members?: Housemate[] };

export type Word = { start: number; end: number; text: string; lineNumber?: number };

/** The state of a home server's shared queue. */
export type Room = {
  playing: boolean; position: number; currentIndex: number; gain: number;
  /** How loud the singer is at home. Homes that can’t change it don’t say. */
  voice?: number;
  queue?: string[]; tracks?: Track[]; loading?: boolean; revision?: string; sequence?: number;
  saved?: string[]; buffered?: string[]; preparing?: string[]; hearts?: Track[]; cueVersion?: number;
  /** When this arrived, by our clock. */
  at: number;
};

export type Home = { name: string; host: string; localOnly: boolean };
export type CoreEvent = {
  token?: number; state?: string; playing?: boolean; position?: number; duration?: number;
  code?: string; message?: string; gone?: boolean;
  /** 1 while the voice is looked for in the song, 2 when it is found, -1 when this song can’t */
  singer?: number;
};

/** A home that announces itself. `open`: a tap is enough, no code. */
export type NearHome = { id: string; name: string; open: boolean };

/** A newer Musyca. */
export type Found = { version: string; size: number };
/** How this Musyca was installed. With "page" the person fetches the new one. */
export type Updates = { kind: "windows" | "AppImage" | "deb" | "page"; found: Found | null };

export type Bridge = {
  /** `updates` is null where Musyca doesn't look for new versions. */
  start(): Promise<{ memory: Record<string, unknown>; updates: Updates | null; home: Home | null; platform: string; test: string | null }>;
  remember(key: string, value: unknown): Promise<void>;
  import(): Promise<{ songs: Track[]; problems: string[] }>;
  lyricsFile(): Promise<string | null>;
  forgetSong(key: string, ext: string): Promise<void>;
  search(text: string): Promise<Video[]>;
  neighbours(id: string): Promise<Video[]>;
  podcasts(text: string): Promise<{ shows: Show[]; episodes: Video[] }>;
  show(id: string, more?: string | null): Promise<Episodes>;
  tvFind(): Promise<TV[]>;
  tvLink(code: string): Promise<TV>;
  tvConnect(tv: TV): Promise<void>;
  tvDo(action: "play" | "add" | "resume" | "pause" | "seek" | "volume" | "close", ...values: unknown[]): Promise<void>;
  onTV(hear: (event: TVEvent) => void): void;
  lyrics(song: { title: string; artist: string; seconds: number }): Promise<{ lrc: string; duration: number } | null>;
  share(id: string): Promise<void>;
  pair(code: string): Promise<Room>;
  /** The homes in this network, and whether the joined one is among them. */
  homeLook(): Promise<{ homes: NearHome[]; mine: boolean }>;
  /** `ask` when the home wants its code first, or when that one was wrong. */
  homeJoin(id: string, code?: string): Promise<Room | { ask: string }>;
  /** Windows and Linux: Musyca draws the window's buttons itself. */
  frame(action: "close" | "minimise" | "zoom"): Promise<void>;
  forgetHome(): Promise<void>;
  control(action: string, params?: Record<string, unknown>): Promise<Room>;
  /** Picked music goes to the home. `fault`: it said no, or nothing. */
  homePut(tracks: unknown[], between: boolean, before: string): Promise<{ room: Room } | { fault: "refused" | "silent" }>;
  homeSongs(): Promise<Track[]>;
  homeCues(key: string): Promise<{ words: Word[]; kind: string; plain?: string | null }>;
  homeSave(song: Track): Promise<void>;
  homeHearts(changes: unknown): Promise<{ heartVersion: number; hearts: Track[]; heartAliases?: Record<string, string> }>;
  /** An older home only knows this computer's own playlists. */
  homePlaylists(listener: string, changes: unknown): Promise<Playlist[] | { own: Playlist[]; house: House }>;
  core(command: Record<string, unknown>): void;
  playing(value: boolean, title?: string): void;
  onCore(hear: (event: CoreEvent) => void): void;
  singer?: boolean;
  onCommand(hear: (action: string) => void): void;
  updateLook(): Promise<Found | null>;
  updateFetch(): Promise<void>;
  /** False if the person said no to the system's question. Otherwise Musyca closes, and the new one opens. */
  updateInstall(): Promise<boolean>;
  updatePage(): Promise<void>;
  /** Percent fetched */
  onUpdate(hear: (part: number) => void): void;
  onImporting(hear: (done: number, all: number) => void): void;
};

export const system = (window as unknown as { musyca: Bridge }).musyca;

/** Where songs and their pictures are. The website's demo has them beside the page. */
export const files = (window as unknown as { musycaFiles?: { song(track: Track): string; cover(track: Track): string; art?(video: Video): string } }).musycaFiles ?? {
  song: (track: Track) => `musyca://song/${track.key}.${track.ext}`,
  cover: (track: Track) => `musyca://cover/${track.key}`,
};

/** What went wrong, without Electron's own words around it. */
export const reason = (error: unknown) =>
  String((error as Error)?.message ?? error).replace(/^Error invoking remote method '[^']*': (\w*Error: )?/, "");

export const seconds = (length: string) => length.split(":").reduce((sum, part) => sum * 60 + (Number(part) || 0), 0);

export const online = (video: Video): Track => ({
  key: "yt-" + video.id, title: video.title, artist: video.artist, ext: "stream", seconds: seconds(video.length), video,
});

export const stamp = (value: number) => {
  const n = Math.floor(Math.max(0, value || 0)), pad = (x: number) => String(x).padStart(2, "0");
  return n >= 3600 ? `${Math.floor(n / 3600)}:${pad(Math.floor((n % 3600) / 60))}:${pad(n % 60)}` : `${Math.floor(n / 60)}:${pad(n % 60)}`;
};

export const countText = (count: number, word = "song") => (count === 1 ? `1 ${word}` : `${count} ${word}s`);

export const length = (tracks: Track[]) => {
  const minutes = Math.floor(tracks.reduce((sum, track) => sum + track.seconds, 0) / 60);
  return minutes > 59 ? `${Math.floor(minutes / 60)}h ${minutes % 60}m` : `${minutes} min`;
};

/** Letters and digits only, without case or accents. */
export const normal = (text: string) => text.normalize("NFKD").toLowerCase().replace(/[^\p{L}\p{N}]/gu, "");

export const matches = (track: Track, query: string) =>
  !query.trim() || `${track.title} ${track.artist}`.toLowerCase().includes(query.trim().toLowerCase());

export function shuffled<T>(items: T[]): T[] {
  const list = [...items];
  for (let i = list.length - 1; i > 0; i--) {
    const j = Math.floor(Math.random() * (i + 1));
    [list[i], list[j]] = [list[j], list[i]];
  }
  return list;
}

/** Where a song's picture is, or null when it has none. */
export function artwork(track: Track, large = false): string | null {
  if (track.video) {
    if (!track.video.art) return null;
    if (files.art) return files.art(track.video);
    const size = large ? 1000 : 240;
    const address = track.video.art.replace(/=w\d+-h\d+[^/]*$/, `=w${size}-h${size}-l90-rj`);
    return "musyca://art/?u=" + encodeURIComponent(address);
  }
  if (track.saved && track.cover) return files.cover(track);
  if (track.remote) return "musyca://home/" + encodeURIComponent(track.key);
  return null;
}
