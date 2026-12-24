// A newer Musyca for Windows and Linux: looked for on GitHub, fetched here, and put in the place of this one.
// Every release has SHA256SUMS and its signature, made with the key that also signs the Android app
// (sign.sh). A file that isn't on that list, or a list from somebody else, is never installed.
"use strict";

const { execFile, spawn } = require("node:child_process");
const { createHash, verify } = require("node:crypto");
const fs = require("node:fs");
const path = require("node:path");

const PLACE = "https://api.github.com/repos/lucaperullo/musyca/releases/latest";
const KEY = `-----BEGIN PUBLIC KEY-----
MIIBojANBgkqhkiG9w0BAQEFAAOCAY8AMIIBigKCAYEA1am98xAy2hngJRTIbSGC
YMnYwFsAAScHXVZlA/qqKq5OyTZscfEt5gMLAMptkdJO7W8ME0UJ9DGhX8VqhL18
JgbBTmFSlQAgeKSFcZlRrstXudYOj/j9m0t1nqbPzNS0GMEbK13ui1dLZlSbnRTp
XsYgmbwxfiHP6le8jDV1y3w/tSKzrKxCRWRzNwB7yzweCnavJpDF5OTvlNdWnS7l
2g+8IBWRSA/dStH/ASP4j3pfzQ8Vffj/WCgEeve3+xi9gNeyPzQoWJyOYZnpkn3y
YWXmkrqaATrnwzhgoIp2ODm74REOp1NryJbeqL3vZLqCRrL20FFRnDQVTtO5Po50
/S59Vk7Ddi+W4VF8OVtE1z0jjJJ4zlRiAQpnwSggsuahlGbCSt7IkATlJGSWsxCW
go5sBNXjVz2rqzEs/PAhLeG6uNKj+7hdmOQvMXPe2KUs2ZOayUEO0AvA95cP+dxi
9iq+ulDtcuZInQKTfpRjybMTrYOik4WOuAdTvbu+8hVXAgMBAAE=
-----END PUBLIC KEY-----`;

/** How this Musyca was installed, and with it the file that replaces it. "page": some other way, and the person
 * fetches it. Null: a store does it, or this is no installed app. */
async function kind(app) {
  if (!app.isPackaged || process.windowsStore) return null;
  if (process.platform === "win32") return "windows";
  if (process.platform !== "linux") return null;
  if (process.env.APPIMAGE) return "AppImage";
  return new Promise((done) => execFile("dpkg-query", ["-S", process.execPath], { timeout: 4000 }, (error) => done(error ? "page" : "deb")));
}
const named = (kind) => kind === "windows" ? `Musyca-windows-${process.arch}.exe` : `Musyca-linux-${process.arch}.${kind}`;

/** Whether version `a` comes after `b`: 1.10.0 after 1.9.3. */
function after(a, b) {
  const [x, y] = [a, b].map((it) => it.replace(/^v/i, "").replace(/[^0-9.].*$/, "").split(".").map(Number));
  for (let i = 0; i < Math.max(x.length, y.length); i++) if ((x[i] || 0) !== (y[i] || 0)) return (x[i] || 0) > (y[i] || 0);
  return false;
}

/** What the release says, or null if it isn't newer or has no file for this app. */
function read(release, own, file) {
  const version = String(release.tag_name ?? "").replace(/^v/i, "");
  if (release.draft || release.prerelease || !after(version, own)) return null;
  const at = (name) => release.assets?.find((it) => it.name === name), mine = at(file);
  if (file && !mine) return null;
  return { version, page: String(release.html_url), file, size: mine?.size ?? 0, address: mine?.browser_download_url, sums: at("SHA256SUMS")?.browser_download_url, signature: at("SHA256SUMS.sig")?.browser_download_url };
}

const headers = { "User-Agent": "Musyca" };
async function look(own, kind, place = PLACE) {
  const answer = await fetch(place, { headers: { ...headers, Accept: "application/vnd.github+json" }, signal: AbortSignal.timeout(15_000) });
  if (!answer.ok) throw new Error("GitHub doesn’t answer right now.");
  return read(await answer.json(), own, kind === "page" ? "" : named(kind));
}

/** A fault that people can read as it is. */
const say = (text) => Object.assign(new Error(text), { plain: true });
const small = async (address) => {
  const answer = await fetch(address, { headers, signal: AbortSignal.timeout(15_000) });
  if (!answer.ok) throw new Error(String(answer.status));
  return Buffer.from(await answer.arrayBuffer());
};
/** The sum this file must have, from the maker's signed list. */
async function promised({ version, file, sums, signature }, key = KEY) {
  if (!sums || !signature) throw say("This version can’t be checked. Nothing was installed.");
  const [list, sign] = await Promise.all([small(sums), small(signature)]);
  if (!verify("sha256", Buffer.concat([Buffer.from(version + "\n"), list]), key, sign)) throw say("The file isn’t from the maker of Musyca. Nothing was installed.");
  const line = list.toString("utf8").split("\n").map((it) => it.trim().split(/\s+/)).find(([, name]) => name === file);
  if (!line) throw say("This version can’t be checked. Nothing was installed.");
  return line[0];
}
async function sumOf(file) {
  const hash = createHash("sha256");
  for await (const part of fs.createReadStream(file)) hash.update(part);
  return hash.digest("hex");
}

/** Fetches the new version into `folder` and makes sure that it is whole and from the same maker. */
async function bring(found, folder, tell, key) {
  const file = path.join(folder, found.file), part = file + ".part", sum = await promised(found, key);
  if (fs.existsSync(file) && await sumOf(file) === sum) return { file, sum };
  await fs.promises.rm(folder, { recursive: true, force: true });
  await fs.promises.mkdir(folder, { recursive: true });
  // It may take long, but it may not stand still.
  const stop = new AbortController();
  let still = setTimeout(() => stop.abort(), 30_000);
  const out = await fs.promises.open(part, "w"), hash = createHash("sha256");
  let got = 0, told = 0;
  try {
    const answer = await fetch(found.address, { headers, signal: stop.signal });
    if (!answer.ok) throw new Error(String(answer.status));
    for await (const bytes of answer.body) {
      still.refresh();
      got += bytes.length;
      if (got > found.size) throw say("The file is larger than announced. Nothing was installed.");
      hash.update(bytes);
      await out.write(bytes);
      const now = Math.floor(100 * got / found.size);
      if (now !== told) tell(told = now);
    }
  } finally { clearTimeout(still); await out.close(); }
  if (got !== found.size || hash.digest("hex") !== sum) { await fs.promises.rm(part, { force: true }); throw say("The file arrived damaged. Try again."); }
  await fs.promises.rename(part, file);
  return { file, sum };
}

const started = (program, args, options) => new Promise((done, failed) => {
  const child = spawn(program, args, { detached: true, stdio: "ignore", ...options });
  child.once("error", failed);
  child.once("spawn", () => { child.unref(); done(); });
});
/** Opens `program` once this app has closed. */
function next(program) {
  // An AppImage tells its app where it lies. The new one finds that out by itself.
  const { APPIMAGE: _, APPDIR: __, ARGV0: ___, OWD: ____, ...env } = process.env;
  return started("/bin/sh", ["-c", 'i=0; while kill -0 "$1" 2>/dev/null && [ $i -lt 150 ]; do sleep .2; i=$((i+1)); done; exec "$2"', "sh", String(process.pid), program], { cwd: "/", env });
}

/** Puts the new version in place. The app closes afterwards, and the new one opens. False: the person said no. */
async function install(kind, { file, sum }, program = process.execPath) {
  if (await sumOf(file).catch(() => "") !== sum) throw say("The file arrived damaged. Try again.");
  if (kind === "windows") { await started(file, ["--updated", "/S", "--force-run"], { cwd: path.dirname(file) }); return true; }
  if (kind === "AppImage") {
    const here = process.env.APPIMAGE, fresh = here + ".new";
    try {
      await fs.promises.copyFile(file, fresh);
      await fs.promises.chmod(fresh, 0o755);
      await fs.promises.rename(fresh, here);
    } catch { await fs.promises.rm(fresh, { force: true }).catch(() => {}); throw say(`Musyca may not change the folder it is in: ${path.dirname(here)}`); }
    await next(here);
    return true;
  }
  // The system asks for the password in its own window. Musyca never sees it.
  const code = await new Promise((done) => execFile("pkexec", ["/usr/bin/apt-get", "install", "-y", "-o", "DPkg::Lock::Timeout=60", file], { maxBuffer: 1 << 24 }, (error) => done(error ? error.code ?? 1 : 0)));
  if (code === 126) return false;
  if (code) throw say(code === "ENOENT" || code === 127 ? "This system doesn’t let apps ask for the password. Fetch the file from the release page." : "The system couldn’t install it. Fetch the file from the release page.");
  await next(program);
  return true;
}

module.exports = { after, bring, install, kind, look, read };
