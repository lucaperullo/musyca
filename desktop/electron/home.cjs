// The shared queue of a home server (../home). The setup code carries the
// server's certificate, and only that certificate is ever trusted.
"use strict";

const https = require("node:https");
const fs = require("node:fs");
const path = require("node:path");
const { X509Certificate } = require("node:crypto");
const { app, safeStorage } = require("electron");

const file = () => path.join(app.getPath("userData"), "home.bin");
let login;

function read() {
  if (login !== undefined) return login;
  try { login = JSON.parse(safeStorage.decryptString(fs.readFileSync(file()))); } catch { login = null; }
  return login;
}

/** A `home1.` setup code, checked as the phone apps check it. */
function invitation(code) {
  const fault = () => new Error("Check the home setup code.");
  if (!code.startsWith("home1.") || code.length > 8192) throw fault();
  let parsed;
  try { parsed = JSON.parse(Buffer.from(code.slice(6), "base64").toString("utf8")); } catch { throw fault(); }
  const { server, password } = parsed ?? {};
  const ip = String(server?.host ?? "").split(".").map(Number);
  const local = ip.length === 4 && ip.every((part) => Number.isInteger(part) && part >= 0 && part < 256)
    && (ip[0] === 10 || (ip[0] === 172 && ip[1] > 15 && ip[1] < 32) || (ip[0] === 192 && ip[1] === 168));
  const port = Number(server?.port);
  if (!local || !(port >= 1024 && port <= 65535) || !server.name || server.name.length > 48 || String(password).length < 20)
    throw new Error("Use a valid local network profile.");
  const cert = Buffer.from(server.cert, "base64");
  new X509Certificate(cert); // throws when it is not one
  return { name: server.name, host: ip.join("."), port, cert: server.cert, localOnly: !!server.localOnly, password };
}

function ask(path, { body, headers = {}, timeout = 7_000, account = read() } = {}) {
  return new Promise((resolve, reject) => {
    if (!account) return reject(new Error("No home server is paired."));
    const cert = new X509Certificate(Buffer.from(account.cert, "base64"));
    const request = https.request({
      host: account.host, port: account.port, path: "/" + path, method: "POST", timeout, ca: cert.toString(),
      // The name inside a home certificate is not its address; the exact certificate is what counts.
      checkServerIdentity: (_, peer) => (peer.raw.equals(cert.raw) ? undefined : new Error("This is not the paired server.")),
      headers: { ...headers, Authorization: "Basic " + Buffer.from(`iphone:${account.password}`).toString("base64") },
    }, (answer) => {
      const parts = [];
      let size = 0;
      answer.on("data", (part) => { size += part.length; if (size > 300e6) request.destroy(); else parts.push(part); });
      answer.on("end", () => {
        const data = Buffer.concat(parts);
        if (answer.statusCode === 200) return resolve(data);
        let message = "Home server unavailable.";
        try { message = JSON.parse(data).error ?? message; } catch { /* not a message */ }
        reject(new Error(message));
      });
      answer.on("error", reject);
    });
    request.on("timeout", () => request.destroy(new Error("The home server did not answer.")));
    request.on("error", reject);
    request.end(body);
  });
}

const json = async (path, options) => JSON.parse(await ask(path, options));

module.exports = {
  profile: () => { const it = read(); return it && { name: it.name, host: it.host, localOnly: it.localOnly }; },
  async pair(code) {
    const account = invitation(code.trim());
    const old = read();
    if (old && old.cert !== account.cert) throw new Error("This computer is paired with another home. Forget it first.");
    const status = await json("jukebox", { body: JSON.stringify({ action: "status" }), account });
    if (!safeStorage.isEncryptionAvailable()) throw new Error("This computer has no place to keep the password safely.");
    fs.writeFileSync(file(), safeStorage.encryptString(JSON.stringify(account)), { mode: 0o600 });
    login = account;
    return status;
  },
  forget() { fs.rmSync(file(), { force: true }); login = null; },
  control: (action, params = {}) =>
    json("jukebox", { body: JSON.stringify({ ...params, action }), timeout: action === "follow" ? 14_000 : 7_000 }),
  hearts: (changes) => json("hearts", { body: JSON.stringify(changes), headers: { "Content-Type": "application/json" } }),
  playlists: (listener, changes) =>
    json("playlists", { body: JSON.stringify(changes), headers: { "Content-Type": "application/json", "X-Listener": listener }, timeout: 10_000 }),
  songs: () => json("songs", { timeout: 5_000 }),
  cues: (key) => json("cues", { headers: { "X-Song": key }, timeout: 5_000 }),
  cover: (id) => ask("cover", { headers: { "X-Song": id } }),
  download: (id) => ask("download", { headers: { "X-Song": id }, timeout: 90_000 }),
};
