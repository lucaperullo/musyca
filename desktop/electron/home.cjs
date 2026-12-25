// The shared queue of a home server (../home). The setup code carries the
// server's certificate, and only that certificate is ever trusted.
"use strict";

const https = require("node:https");
const tls = require("node:tls");
const fs = require("node:fs");
const path = require("node:path");
const { createHash, X509Certificate } = require("node:crypto");
const { app, safeStorage } = require("electron");
const { services } = require("./lan.cjs");

const file = () => path.join(app.getPath("userData"), "home.bin");
let login;

/** Some Linux desktops have no keyring. There the key is kept in a file that only this user can read. */
function vault() {
  if (process.platform === "linux" && !safeStorage.isEncryptionAvailable()) safeStorage.setUsePlainTextEncryption(true);
  return safeStorage.isEncryptionAvailable();
}

function read() {
  if (login !== undefined) return login;
  vault();
  try { login = JSON.parse(safeStorage.decryptString(fs.readFileSync(file()))); } catch { login = null; }
  return login;
}

/** At home, not somewhere on the internet. */
function local(host) {
  const ip = String(host ?? "").split(".").map(Number);
  return ip.length === 4 && ip.every((part) => Number.isInteger(part) && part >= 0 && part < 256)
    && (ip[0] === 10 || (ip[0] === 172 && ip[1] > 15 && ip[1] < 32) || (ip[0] === 192 && ip[1] === 168)) ? ip.join(".") : null;
}

/** A `home1.` setup code, checked as the phone apps check it. */
function invitation(code) {
  const fault = () => new Error("Check the home setup code.");
  if (!code.startsWith("home1.") || code.length > 8192) throw fault();
  try { return profile(JSON.parse(Buffer.from(code.slice(6), "base64").toString("utf8"))); } catch (error) { throw error instanceof SyntaxError ? fault() : error; }
}
function profile(welcome) {
  const { server, password } = welcome ?? {}, host = local(server?.host);
  const port = Number(server?.port);
  if (!host || !(port >= 1024 && port <= 65535) || !server.name || server.name.length > 48 || String(password).length < 20)
    throw new Error("Use a valid local network profile.");
  const cert = Buffer.from(server.cert, "base64");
  new X509Certificate(cert); // throws when it is not one
  return { name: server.name, host, port, cert: server.cert, localOnly: !!server.localOnly, password };
}

const mark = (cert) => createHash("sha256").update(cert).digest("hex").slice(0, 32);

// ---- Homes in this network. They say so themselves (see announce.py), and which certificate is theirs.

const around = new Map();

async function look(ms = 1_300) {
  const seen = new Map();
  await services("_musyca._tcp", ({ text, address, port }) => {
    if (/^[0-9a-f]{32}$/.test(text.id ?? "") && local(address) && port >= 1024)
      seen.set(text.id, { id: text.id, name: (text.n || "Home").slice(0, 48), host: address, port, open: text.join === "open" });
  }, ms);
  around.clear();
  for (const [id, it] of seen) around.set(id, it);
  const account = read(), mine = account && seen.get(mark(Buffer.from(account.cert, "base64")));
  // The router may have given the home another address since.
  if (mine && (mine.host !== account.host || mine.port !== account.port)) save({ ...account, host: mine.host, port: mine.port });
  return { homes: [...seen.values()].filter((it) => it !== mine).map(({ id, name, open }) => ({ id, name, open })), mine: !!mine };
}

/** The certificate at that address, if it is the announced one. */
function meet({ host, port, id }) {
  return new Promise((done, fail) => {
    const socket = tls.connect({ host, port, rejectUnauthorized: false }), end = (error, value) => { socket.destroy(); if (error) fail(error); else done(value); };
    socket.setTimeout(6_000, () => end(new Error("The home server did not answer.")));
    socket.on("error", fail);
    socket.on("secureConnect", () => {
      const cert = socket.getPeerCertificate()?.raw;
      if (cert && mark(cert) === id) end(null, cert.toString("base64")); else end(new Error("This is not the home it claims to be."));
    });
  });
}

/** Joining with a tap: the home gives this computer a key of its own. `{ ask }` when it wants its code first. */
async function join(id, guest) {
  const place = around.get(id);
  if (!place) throw new Error("This home is not in reach any more.");
  const cert = await meet(place);
  let welcome;
  try { welcome = JSON.parse(await ask("join", { body: JSON.stringify(guest), account: { ...place, cert, password: "" } })); } catch (error) {
    if (error.asks === "code") return { ask: error.message };
    throw error;
  }
  if (welcome?.server?.cert !== cert) throw new Error("This is not the home it claims to be.");
  return enter({ ...profile(welcome), host: place.host, port: place.port });
}

function save(account) {
  if (!vault()) throw new Error("This computer has no place to keep the password safely.");
  fs.writeFileSync(file(), safeStorage.encryptString(JSON.stringify(account)), { mode: 0o600 });
  login = account;
}
async function enter(account) {
  const old = read();
  if (old && old.cert !== account.cert) throw new Error("This computer is paired with another home. Forget it first.");
  const status = await json("jukebox", { body: JSON.stringify({ action: "status" }), account });
  save(account);
  return status;
}

/** `timeout`: how long nothing may arrive. `within`: how long all of it may take. */
function ask(path, { body, headers = {}, timeout = 7_000, within, account = read() } = {}) {
  return new Promise((resolve, reject) => {
    if (!account) return reject(new Error("No home server is paired."));
    const cert = new X509Certificate(Buffer.from(account.cert, "base64"));
    const request = https.request({
      host: account.host, port: account.port, path: "/" + path, method: "POST", timeout, ca: cert.toString(), ...(within && { signal: AbortSignal.timeout(within) }),
      // The name inside a home certificate is not its address; the exact certificate is what counts.
      checkServerIdentity: (_, peer) => (peer.raw.equals(cert.raw) ? undefined : new Error("This is not the paired server.")),
      headers: { ...headers, ...(account.password && { Authorization: "Basic " + Buffer.from(`iphone:${account.password}`).toString("base64") }) },
    }, (answer) => {
      const parts = [];
      let size = 0;
      answer.on("data", (part) => { size += part.length; if (size > 300e6) request.destroy(); else parts.push(part); });
      answer.on("end", () => {
        const data = Buffer.concat(parts);
        if (answer.statusCode === 200) return resolve(data);
        let told = {};
        try { told = JSON.parse(data) ?? {}; } catch { /* not a message */ }
        reject(Object.assign(new Error(told.error ?? "Home server unavailable."), { asks: told.ask, refused: true }));
      });
      answer.on("error", reject);
    });
    request.on("timeout", () => request.destroy(new Error("The home server did not answer.")));
    request.on("error", reject);
    request.end(body);
  });
}

const json = async (path, options) => JSON.parse(await ask(path, options));
const jukebox = (command, limit) => json("jukebox", { body: JSON.stringify(command), ...limit });
const songs = (limit = { timeout: 5_000 }) => json("songs", limit);

/** Picked music goes to the home, within about eight seconds: `{ room }`, or `{ fault }` when it doesn't play there.
 * `between`: a song on its own, between those the home plays. `before`: the revision of the queue it had. */
async function put(list, between, before) {
  const same = (a, b) => (a.video ? a.video.id === b.video?.id : a.remote === b.remote), [first] = list;
  let fault = "silent";
  for (let attempt = 0; attempt < 2; attempt++) {
    try { return { room: await jukebox({ action: between ? "now" : "set", tracks: list }, { within: 5_000 }) }; } catch (error) {
      if (error.refused) {
        fault = "refused";
        if (attempt) break;
        // Its files may have changed since they were last asked for.
        const there = new Set((await songs({ within: 5_000 }).catch(() => [])).map((it) => it.remote));
        list = list.filter((it) => it.video || there.has(it.remote));
        if (list[0] !== first) break;
      } else {
        // No answer. It may have heard it all the same.
        const room = await jukebox({ action: "status" }, { within: 2_500 }).catch(() => null), song = room?.tracks?.[room.currentIndex];
        if (!room) break;
        if (room.playing && room.revision !== before && song && same(first, song)) return { room };
      }
    }
  }
  return { fault };
}

module.exports = {
  profile: () => { const it = read(); return it && { name: it.name, host: it.host, localOnly: it.localOnly }; },
  pair: async (code) => enter(invitation(code.trim())),
  look, join,
  forget() { fs.rmSync(file(), { force: true }); login = null; },
  control: (action, params = {}) => jukebox({ ...params, action }, { timeout: action === "follow" ? 14_000 : 7_000 }),
  put, songs: () => songs(),
  hearts: (changes) => json("hearts", { body: JSON.stringify(changes), headers: { "Content-Type": "application/json" } }),
  playlists: (listener, changes) =>
    json("playlists", { body: JSON.stringify(changes), headers: { "Content-Type": "application/json", "X-Listener": listener }, timeout: 10_000 }),
  cues: (key) => json("cues", { headers: { "X-Song": key }, timeout: 5_000 }),
  cover: (id) => ask("cover", { headers: { "X-Song": id } }),
  download: (id) => ask("download", { headers: { "X-Song": id }, timeout: 90_000 }),
};
