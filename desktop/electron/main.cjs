// Musyca's window, files and system connections. The page itself has no access to any of them except
// through the calls in preload.cjs.
"use strict";

const { app, BrowserWindow, Menu, Tray, dialog, ipcMain, nativeImage, protocol, screen, session, shell } = require("electron");
const { spawn } = require("node:child_process");
const { createHash, randomBytes } = require("node:crypto");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const readline = require("node:readline");
const { Readable } = require("node:stream");
const catalog = require("./catalog.cjs");
const home = require("./home.cjs");
const tv = require("./tv.cjs");
const updates = require("./updates.cjs");

const PAGE = "musyca://app/";
const AUDIO = ["mp3", "m4a", "aac", "flac", "wav", "ogg", "opus", "webm"];
const TYPES = {
  html: "text/html", js: "text/javascript", css: "text/css", svg: "image/svg+xml", png: "image/png", jpg: "image/jpeg",
  woff2: "font/woff2", mp3: "audio/mpeg", m4a: "audio/mp4", aac: "audio/aac", flac: "audio/flac", wav: "audio/wav",
  ogg: "audio/ogg", opus: "audio/ogg", webm: "audio/webm",
};
const LIMIT = 256 * 1024 * 1024;
const windows = process.platform === "win32", mac = process.platform === "darwin";

/** Switches for trying the app from its source. A packaged app has none of them. */
const trial = app.isPackaged ? {} : process.env;
if (trial.MUSYCA_DATA) app.setPath("userData", trial.MUSYCA_DATA);
app.setName("Musyca");
if (windows) app.setAppUserModelId("io.github.lucaperullo.musyca");
if (!app.requestSingleInstanceLock()) app.quit();

protocol.registerSchemesAsPrivileged([
  { scheme: "musyca", privileges: { standard: true, secure: true, supportFetchAPI: true, stream: true, corsEnabled: true } },
]);

const folder = (name) => path.join(app.getPath("userData"), name);
const music = (name) => path.join(folder("Songs"), name);
/** Keys are ours: a hash, a video or a server id. Nothing that could climb out of the folder. */
const safe = (key) => /^[A-Za-z0-9_-]{1,128}$/.test(key);

/** The page served by Vite while working on it. */
const dev = trial.MUSYCA_DEV;

/** What the computer is set to, for the catalogue's own words. */
const language = () => app.getPreferredSystemLanguages()[0] ?? "en-US";

let window = null, tray = null, playing = false, quitting = false;

/** What the others at home call this computer */
const computer = () => os.hostname().replace(/\.(local|lan|home)$/i, "").replace(/-/g, " ").slice(0, 48) || "Computer";

// ---- What the app remembers

let memory = {};
let writing = null;
function recall() {
  try { memory = JSON.parse(fs.readFileSync(folder("musyca.json"), "utf8")); } catch { memory = {}; }
}
function keep() {
  clearTimeout(writing);
  writing = null;
  const target = folder("musyca.json");
  fs.writeFileSync(target + ".new", JSON.stringify(memory));
  fs.renameSync(target + ".new", target);
}

// ---- Files of the library

function ranged(file, type, request) {
  let size;
  try { size = fs.statSync(file).size; } catch { return new Response(null, { status: 404 }); }
  const headers = { "Content-Type": type, "Accept-Ranges": "bytes", "Access-Control-Allow-Origin": "*" };
  const wanted = /bytes=(\d*)-(\d*)/.exec(request.headers.get("Range") ?? "");
  let start = 0, end = size - 1, status = 200;
  if (wanted && (wanted[1] || wanted[2])) {
    start = wanted[1] ? Number(wanted[1]) : Math.max(0, size - Number(wanted[2]));
    end = wanted[1] && wanted[2] ? Math.min(Number(wanted[2]), size - 1) : size - 1;
    if (start > end) return new Response(null, { status: 416, headers: { "Content-Range": `bytes */${size}` } });
    status = 206;
    headers["Content-Range"] = `bytes ${start}-${end}/${size}`;
  }
  headers["Content-Length"] = String(end - start + 1);
  return new Response(Readable.toWeb(fs.createReadStream(file, { start, end })), { status, headers });
}

/** Pictures of online songs, kept on disk and only from the hosts YouTube Music uses. */
async function art(address) {
  const url = new URL(address);
  if (url.protocol !== "https:" || !/(^|\.)(googleusercontent\.com|ggpht\.com|ytimg\.com)$/.test(url.hostname))
    return new Response(null, { status: 403 });
  const file = path.join(folder("Covers"), createHash("sha256").update(address).digest("hex"));
  let data;
  try { data = await fs.promises.readFile(file); } catch {
    const answer = await fetch(address, { credentials: "omit", signal: AbortSignal.timeout(15_000) });
    if (!answer.ok || !answer.headers.get("content-type")?.startsWith("image/")) return new Response(null, { status: 404 });
    data = Buffer.from(await answer.arrayBuffer());
    if (data.length < 4e6) fs.promises.writeFile(file, data).catch(() => {});
  }
  return new Response(data, { headers: { "Content-Type": "image/jpeg", "Access-Control-Allow-Origin": "*", "Cache-Control": "max-age=604800" } });
}

async function serve(request) {
  const url = new URL(request.url), name = decodeURIComponent(url.pathname.slice(1));
  try {
    if (url.host === "app") {
      const root = path.join(__dirname, "..", "dist"), file = path.join(root, name || "index.html");
      if (!file.startsWith(root + path.sep)) return new Response(null, { status: 403 });
      return new Response(await fs.promises.readFile(file), { headers: { "Content-Type": TYPES[path.extname(file).slice(1)] ?? "application/octet-stream" } });
    }
    if (url.host === "art") return await art(url.searchParams.get("u"));
    if (url.host === "home" && name.length < 200) {
      const cover = await home.cover(name);
      return new Response(cover, { headers: { "Content-Type": "image/jpeg", "Access-Control-Allow-Origin": "*" } });
    }
    const [key, extension] = name.split(".");
    if (!safe(key)) return new Response(null, { status: 403 });
    if (url.host === "cover") return ranged(music(key + ".jpg"), "image/jpeg", request);
    if (url.host === "song" && AUDIO.includes(extension)) return ranged(music(`${key}.${extension}`), TYPES[extension], request);
  } catch { /* answered below */ }
  return new Response(null, { status: 404 });
}

async function describe(file, extension, key) {
  const { parseFile, selectCover } = await import("music-metadata");
  let meta = { common: {}, format: {} };
  try { meta = await parseFile(file, { duration: true }); } catch { /* untagged: the file name will do */ }
  const base = path.basename(file, path.extname(file));
  const [artist, ...rest] = base.split(" - ");
  const picture = selectCover(meta.common.picture);
  if (picture) {
    const image = nativeImage.createFromBuffer(Buffer.from(picture.data));
    if (!image.isEmpty()) {
      const { width, height } = image.getSize();
      const small = Math.max(width, height) > 900 ? image.resize(width > height ? { width: 900 } : { height: 900 }) : image;
      await fs.promises.writeFile(music(key + ".jpg"), small.toJPEG(88));
    }
  }
  return {
    key, ext: extension, saved: true, cover: !!picture,
    title: meta.common.title || (rest.length ? rest.join(" - ") : base),
    artist: meta.common.artist || (rest.length ? artist : "[Unknown Artist]"),
    seconds: meta.format.duration || 0,
  };
}

async function bring(files) {
  const songs = [], problems = [];
  for (const file of files) {
    const name = path.basename(file), extension = path.extname(file).slice(1).toLowerCase();
    try {
      if (!AUDIO.includes(extension)) throw new Error("this kind of file is not supported");
      if ((await fs.promises.stat(file)).size > LIMIT) throw new Error("it is larger than 256 MB");
      const hash = createHash("sha256");
      for await (const part of fs.createReadStream(file)) hash.update(part);
      const key = hash.digest("hex");
      await fs.promises.copyFile(file, music(`${key}.${extension}`));
      songs.push(await describe(file, extension, key));
    } catch (error) { problems.push(`${name}: ${error.message}`); }
    window?.webContents.send("importing", songs.length + problems.length, files.length);
  }
  return { songs, problems };
}

// ---- YouTube playback, in its own program

let core = null;
/** How loud the music and its singer are, for an engine that starts anew */
const told = {};
function engine() {
  if (core) return core;
  const name = windows ? "musyca-core.exe" : "musyca-core";
  const program = app.isPackaged ? path.join(process.resourcesPath, "core", name)
    : trial.MUSYCA_CORE || path.join(__dirname, "../../engine/out", `${{ win32: "win", darwin: "mac" }[process.platform] ?? process.platform}-${process.arch}`, name);
  if (!program) throw new Error("The playback engine is missing.");
  // What tells the singer from the music
  const singer = app.isPackaged ? path.join(process.resourcesPath, "core", "sing.bin") : path.join(__dirname, "../../engine/sing/sing.bin");
  core = spawn(program, [folder("Engine"), singer], { stdio: ["pipe", "pipe", "ignore"], windowsHide: true });
  const own = core;
  readline.createInterface({ input: core.stdout }).on("line", (line) => {
    try { window?.webContents.send("core", JSON.parse(line)); } catch { /* not an event */ }
  });
  const gone = () => {
    if (core !== own) return;
    core = null;
    window?.webContents.send("core", { gone: true });
  };
  core.on("exit", gone);
  core.on("error", gone);
  core.stdin.on("error", () => {});
  for (const command of Object.values(told)) core.stdin.write(JSON.stringify(command) + "\n");
  return core;
}

// ---- A TV

const near = new Map();
let remote = null, tries = 0;
async function leaveTV() {
  const old = remote;
  remote = null;
  tries++;
  await old?.close();
}
/** By its place in the network as this side found it, or by the number its code stood for. */
async function reachTV({ id, kind, screen }) {
  await leaveTV();
  const known = kind === "code" && /^[\w-]{8,200}$/.test(screen) ? { kind, screen } : near.get(id);
  if (!known) throw new Error("Look for this TV again.");
  const turn = tries;
  const next = await tv.connect(known, (event) => {
    if (turn !== tries) return;
    if (event.gone) remote = null;
    window?.webContents.send("tv", event);
  });
  if (turn === tries) remote = next; else await next.close();
}

// ---- A newer version

const update = { kind: null, ready: null, busy: false };
/** What was found before Musyca was closed, unless it has been installed since. */
function foundUpdate() {
  const { updateFound: found } = memory;
  if (found && updates.after(found.version, version())) return found;
  if (found) { delete memory.updateFound; keep(); }
  // Its file has done its work.
  fs.rm(folder("Update"), { recursive: true, force: true }, () => {});
  return null;
}
const version = () => trial.MUSYCA_VERSION ?? app.getVersion();
/** The page shows what people can read, and only that. */
async function carefully(work) {
  if (update.busy) throw new Error("One moment, please.");
  update.busy = true;
  try { return await work(); } catch (error) { throw new Error(error.plain ? error.message : "Check your connection and try again."); } finally { update.busy = false; }
}

// ---- What the page may ask for

const calls = {
  async start() {
    // A page that starts afresh knows nothing of the song before it.
    core?.kill();
    core = null;
    void leaveTV();
    update.kind = trial.MUSYCA_UPDATES ? trial.MUSYCA_KIND : await updates.kind(app);
    return { memory, updates: update.kind && { kind: update.kind, found: foundUpdate() }, home: home.profile(), platform: trial.MUSYCA_PLATFORM ?? process.platform, test: trial.MUSYCA_TEST ?? null };
  },
  remember(key, value) {
    memory[key] = value;
    writing ??= setTimeout(keep, 400);
  },
  async import() {
    if (trial.MUSYCA_IMPORT) {
      const root = trial.MUSYCA_IMPORT, files = await fs.promises.readdir(root, { recursive: true });
      return bring(files.map((name) => path.join(root, name)).filter((file) => AUDIO.includes(path.extname(file).slice(1).toLowerCase())));
    }
    const choice = await dialog.showOpenDialog(window, {
      title: "Add Music", properties: ["openFile", "multiSelections"], filters: [{ name: "Music", extensions: AUDIO }],
    });
    return choice.canceled ? { songs: [], problems: [] } : bring(choice.filePaths);
  },
  async lyricsFile() {
    const choice = await dialog.showOpenDialog(window, {
      title: "Import timed lyrics", properties: ["openFile"], filters: [{ name: "Timed lyrics", extensions: ["lrc", "txt"] }],
    });
    if (choice.canceled || (await fs.promises.stat(choice.filePaths[0])).size > 1e6) return null;
    return fs.promises.readFile(choice.filePaths[0], "utf8");
  },
  async forgetSong(key, extension) {
    if (!safe(key) || !AUDIO.includes(extension)) return;
    // To the system's bin, so a slip can be undone.
    for (const file of [music(`${key}.${extension}`), music(key + ".jpg")]) if (fs.existsSync(file)) await shell.trashItem(file);
  },
  search: (text) => catalog.search(String(text).slice(0, 200), language()),
  neighbours: (id) => catalog.neighbours(String(id), language()),
  podcasts: (text) => catalog.podcasts(String(text).slice(0, 200), language()),
  show: (id, more) => catalog.show(String(id), more ? String(more) : null, language()),
  async tvFind() {
    near.clear();
    const found = await tv.find();
    for (const it of found) near.set(it.id, it);
    return found.map(({ id, name, kind }) => ({ id, name, kind }));
  },
  tvLink: (code) => tv.link(String(code)),
  tvConnect: (it) => reachTV(it),
  async tvDo(action, ...values) {
    if (action === "close") return leaveTV();
    if (!["play", "add", "resume", "pause", "seek", "volume"].includes(action)) throw new Error("Not allowed.");
    if (!remote) throw new Error("No TV is connected.");
    await remote[action](...values);
  },
  updateLook: () => carefully(async () => {
    const found = await updates.look(version(), update.kind, trial.MUSYCA_UPDATES);
    memory.updateFound = found ?? undefined;
    keep();
    return found;
  }),
  updateFetch: () => carefully(async () => {
    update.ready = await updates.bring(memory.updateFound, folder("Update"), (part) => window?.webContents.send("update", part), trial.MUSYCA_KEY);
  }),
  updateInstall: () => carefully(async () => {
    if (writing) keep();
    if (!await updates.install(update.kind, update.ready)) return false;
    quitting = true;
    app.quit();
    return true;
  }),
  updatePage: () => shell.openExternal(/^https:\/\/github\.com\/lucaperullo\/musyca\//.test(memory.updateFound?.page) ? memory.updateFound.page : "https://github.com/lucaperullo/musyca/releases/latest"),
  lyrics: (song) => catalog.lyrics({ title: String(song.title), artist: String(song.artist), seconds: Number(song.seconds) || 0 }),
  share: (id) => shell.openExternal("https://music.youtube.com/watch?v=" + encodeURIComponent(id)),
  pair: (code) => home.pair(String(code)),
  homeLook: () => home.look(),
  frame(action) {
    if (action === "close") window?.close();
    else if (action === "minimise") window?.minimize();
    else if (window?.isMaximized()) window.unmaximize(); else window?.maximize();
  },
  homePut: (tracks, between, before) => home.put(tracks, !!between, String(before)),
  homeJoin(id, code) {
    memory.device ||= randomBytes(16).toString("hex");
    keep();
    return home.join(String(id), { device: memory.device, name: computer(), ...(code && { code: String(code).slice(0, 64) }) });
  },
  forgetHome: () => home.forget(),
  control: (action, params) => home.control(String(action), params),
  homeSongs: () => home.songs(),
  homeCues: (key) => home.cues(String(key)),
  homeHearts: (changes) => home.hearts(changes),
  homePlaylists: (listener, { about, ...changes }) =>
    home.playlists(String(listener).replace(/[^a-z0-9]/g, ""), { ...changes, ...(about && { about: { ...about, name: computer() } }) }),
  async homeSave(song) {
    if (!safe(song.key) || !AUDIO.includes(song.ext)) throw new Error("This song cannot be saved.");
    const data = await home.download(String(song.remote));
    if (!song.key.startsWith("nd-") && createHash("sha256").update(data).digest("hex") !== song.key)
      throw new Error("Could not verify the download.");
    await fs.promises.writeFile(music(`${song.key}.${song.ext}`), data);
  },
};
for (const [name, call] of Object.entries(calls)) {
  ipcMain.handle(name, async (event, ...values) => {
    if (!event.senderFrame?.url.startsWith(PAGE) && !(dev && event.senderFrame?.url.startsWith(dev))) throw new Error("Not allowed.");
    return call(...values);
  });
}
ipcMain.on("core", (_, command) => {
  if (command.do === "volume" || command.do === "singer") {
    told[command.do] = command;
    if (!core) return; // it hears of it when it starts
  }
  if (command.do === "file") {
    // The page names a song; only this side knows where its file is.
    if (!safe(command.key) || !AUDIO.includes(command.ext)) return;
    command = { do: "file", token: command.token, ms: command.ms, path: music(`${command.key}.${command.ext}`) };
  }
  try { engine().stdin.write(JSON.stringify(command) + "\n"); } catch (error) {
    window?.webContents.send("core", { token: command.token, state: "error", message: error.message });
  }
});
// The window's own buttons keep their place in the title bar, which grows with everything else.
ipcMain.on("scale", (_, by) => {
  if (!window || !(by >= 1 && by <= 1.4)) return;
  if (mac) window.setWindowButtonPosition({ x: 19, y: Math.round(26 * by - 7) });
  else window.setTitleBarOverlay({ color: "#00000000", symbolColor: "#ffffff", height: Math.round(52 * by) });
});
ipcMain.on("playing", (_, value, title) => {
  playing = !!value;
  tray?.setToolTip(title ? `Musyca: ${title}` : "Musyca");
});

// ---- The window

function show() {
  if (!window) return open();
  window.show();
  if (window.isMinimized()) window.restore();
  window.focus();
}

function open() {
  // Its last size, if this screen has room for it.
  const { workAreaSize: room } = screen.getPrimaryDisplay(), [w, h, full] = memory.window ?? [1024, 768];
  const width = Math.min(w, room.width), height = Math.min(h, room.height);
  window = new BrowserWindow({
    width, height, minWidth: 380, minHeight: 480, backgroundColor: "#230a1c", show: false, title: "Musyca",
    icon: path.join(__dirname, "..", "build", "icon.png"),
    titleBarStyle: "hidden", trafficLightPosition: { x: 19, y: 19 },
    webPreferences: { preload: path.join(__dirname, "preload.cjs"), sandbox: true, contextIsolation: true },
  });
  window.once("ready-to-show", () => {
    if (full) window.maximize();
    if (trial.MUSYCA_TEST === undefined) window.show(); else window.showInactive();
  });
  let settled = 0;
  window.on("resize", () => {
    clearTimeout(settled);
    settled = setTimeout(() => {
      if (!window || window.isMinimized() || window.isFullScreen()) return;
      memory.window = [window.getNormalBounds().width, window.getNormalBounds().height, window.isMaximized()];
      writing ??= setTimeout(keep, 400);
    }, 300);
  });
  window.on("close", (event) => {
    // Music goes on from the tray. Opening Musyca again brings the window back.
    if (quitting || !playing) return;
    event.preventDefault();
    window.hide();
  });
  window.on("closed", () => { window = null; app.quit(); });
  window.webContents.setWindowOpenHandler(({ url }) => {
    if (/^https:\/\/(github\.com\/(lucaperullo|ymusic-io)\/|www\.youtube\.com\/terms)/.test(url)) shell.openExternal(url);
    return { action: "deny" };
  });
  window.webContents.on("will-navigate", (event) => event.preventDefault());
  window.loadURL(dev ?? PAGE);
}

app.on("second-instance", show);
app.on("activate", show);
app.on("before-quit", () => { quitting = true; if (writing) keep(); core?.stdin.end(); void leaveTV(); });
app.whenReady().then(() => {
  for (const name of ["Songs", "Covers"]) fs.mkdirSync(folder(name), { recursive: true });
  recall();
  protocol.handle("musyca", serve);
  session.defaultSession.setPermissionRequestHandler((_, __, answer) => answer(false));
  if (!mac) Menu.setApplicationMenu(null);
  else if (!app.isPackaged) app.dock.setIcon(path.join(__dirname, "..", "build", "icon.png"));
  open();
  const send = (action) => () => window?.webContents.send("command", action);
  if (!mac) {
    tray = new Tray(nativeImage.createFromPath(path.join(__dirname, "..", "build", "icon.png")).resize({ width: windows ? 16 : 22 }));
    tray.setToolTip("Musyca");
    tray.on("click", show);
    tray.setContextMenu(Menu.buildFromTemplate([
      { label: "Show Musyca", click: show }, { type: "separator" },
      { label: "Play or Pause", click: send("toggle") }, { label: "Next", click: send("next") },
      { label: "Previous", click: send("previous") }, { type: "separator" },
      { label: "Quit", click: () => { quitting = true; app.quit(); } },
    ]));
  }
});
