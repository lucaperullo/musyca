// Playing a song's video on a TV, in the TV's own YouTube app. Musyca only says what to play and acts as
// the remote control. A TV is found by Google Cast or DIAL, or linked with the code its YouTube app shows.
"use strict";

const crypto = require("node:crypto"), dgram = require("node:dgram"), tls = require("node:tls");

const LOUNGE = "https://www.youtube.com/api/lounge";
const YOUTUBE = "233637DE"; // YouTube's number among the Cast apps
const VIDEO = /^[A-Za-z0-9_-]{11}$/, LOCAL = /^(10\.|127\.|169\.254\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.)/;
const wait = (ms) => new Promise((done) => setTimeout(done, ms));
const NOT_THERE = "The TV didn’t answer. Check that it is on and in the same Wi-Fi.";

// ---- Finding them

/** Asks everyone on the network and hands on each answer. Answers come back to the same port. */
function shout(port, address, packets, heard, ms) {
  return new Promise((done) => {
    const socket = dgram.createSocket({ type: "udp4", reuseAddr: true });
    const end = () => { try { socket.close(); } catch { /* closed */ } done(); };
    socket.on("message", (data, from) => { try { heard(data, from.address); } catch { /* not an answer */ } });
    socket.on("error", end);
    socket.bind(0, () => {
      const say = () => packets.forEach((packet) => socket.send(packet, port, address, () => {}));
      say();
      setTimeout(say, 700).unref();
      setTimeout(end, ms);
    });
  });
}

/** The records of a DNS answer. */
function records(data) {
  let at = 12;
  const name = () => {
    let text = "", back = 0;
    for (let jumps = 0; jumps < 20;) {
      const size = data[at++];
      if (!size) break;
      if (size >= 192) { const to = ((size & 63) << 8) | data[at++]; back ||= at; at = to; jumps++; continue; }
      text += (text ? "." : "") + data.toString("utf8", at, at + size);
      at += size;
    }
    if (back) at = back;
    return text;
  };
  const [questions, ...rest] = [4, 6, 8, 10].map((it) => data.readUInt16BE(it)), found = [];
  for (let i = 0; i < questions; i++) { name(); at += 4; }
  for (let i = rest[0] + rest[1] + rest[2]; i > 0 && at < data.length; i--) {
    const owner = name(), type = data.readUInt16BE(at), size = data.readUInt16BE(at + 8);
    at += 10;
    const end = at + size, one = { owner, type };
    if (type === 1) one.address = [...data.subarray(at, end)].join(".");
    if (type === 33) { one.port = data.readUInt16BE(at + 4); at += 6; one.host = name(); }
    if (type === 16) {
      one.text = {};
      for (let k = at; k < end; k += data[k] + 1) {
        const [key, ...value] = data.toString("utf8", k + 1, k + 1 + data[k]).split("=");
        one.text[key] = value.join("=");
      }
    }
    found.push(one);
    at = end;
  }
  return found;
}

function castDevices(add, ms) {
  const labels = "_googlecast._tcp.local".split(".").flatMap((it) => [it.length, ...Buffer.from(it)]);
  const question = Buffer.from([0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, ...labels, 0, 0, 12, 0x80, 1]);
  return shout(5353, "224.0.0.251", [question], (data, from) => {
    const all = records(data), text = all.find((it) => it.type === 16 && it.text.id)?.text, place = all.find((it) => it.type === 33);
    // The first capability is a picture. Speakers have none.
    if (text && place && Number(text.ca) & 1) add({ id: "cast:" + text.id, name: text.fn || "TV", kind: "cast", address: from, port: place.port });
  }, ms);
}

const xml = (text, tag) => text.match(new RegExp(`<(?:\\w+:)?${tag}[^>]*>([^<]*)<`))?.[1]
  ?.replace(/&(amp|lt|gt|quot|apos);/g, (_, it) => ({ amp: "&", lt: "<", gt: ">", quot: '"', apos: "'" })[it]).trim();
/** Only addresses at home, as a TV's answer could name any. */
const near = (url) => { try { const it = new URL(url); return it.protocol === "http:" && LOCAL.test(it.hostname) ? it.href : null; } catch { return null; } };
const home = (url, options = {}) => fetch(url, { redirect: "error", signal: AbortSignal.timeout(6_000), ...options });

function dialDevices(add, ms) {
  const seen = new Set(), looking = [];
  const question = Buffer.from('M-SEARCH * HTTP/1.1\r\nHOST: 239.255.255.250:1900\r\nMAN: "ssdp:discover"\r\nMX: 1\r\nST: urn:dial-multiscreen-org:service:dial:1\r\n\r\n');
  const look = async (place) => {
    const answer = await home(place), about = await answer.text(), apps = near(answer.headers.get("application-url"));
    if (!apps) return;
    const app = apps.replace(/\/?$/, "/") + "YouTube";
    if ((await home(app)).ok) add({ id: "dial:" + (xml(about, "UDN") ?? place), name: xml(about, "friendlyName") || "TV", kind: "dial", app });
  };
  return shout(1900, "239.255.255.250", [question], (data) => {
    const place = near(data.toString().match(/^location:\s*(\S+)/im)?.[1]);
    if (!place || seen.has(place)) return;
    seen.add(place);
    looking.push(look(place).catch(() => {}));
  }, ms).then(() => Promise.all(looking));
}

/** Every TV in this Wi-Fi with YouTube. One that answers both ways is listed once, as a Cast device. */
async function find(ms = 3_000) {
  const found = new Map(), add = (tv) => found.set(tv.id, tv);
  await Promise.all([castDevices(add, ms), dialDevices(add, ms)]);
  const all = [...found.values()], host = (tv) => tv.address ?? new URL(tv.app).hostname;
  return all.filter((tv) => tv.kind === "cast" || !all.some((it) => it.kind === "cast" && host(it) === host(tv)))
    .sort((a, b) => a.name.localeCompare(b.name));
}

// ---- Opening YouTube there. Each way ends in the number YouTube knows the screen by

/** One message of the Cast protocol: six protobuf fields after their length. */
function pack(to, space, payload) {
  const field = (number, text) => {
    const body = Buffer.from(text), size = [];
    for (let left = body.length; ; left >>>= 7) { size.push(left > 127 ? (left & 127) | 128 : left); if (left < 128) break; }
    return Buffer.concat([Buffer.from([(number << 3) | 2, ...size]), body]);
  };
  const body = Buffer.concat([Buffer.from([8, 0]), field(2, "musyca"), field(3, to), field(4, "urn:x-cast:com.google." + space), Buffer.from([40, 0]), field(6, JSON.stringify(payload))]);
  const size = Buffer.alloc(4);
  size.writeUInt32BE(body.length);
  return Buffer.concat([size, body]);
}
function unpack(body) {
  const fields = {};
  for (let at = 0; at < body.length;) {
    const number = () => { let value = 0; for (let shift = 0; ; shift += 7) { const it = body[at++]; value += (it & 127) * 2 ** shift; if (it < 128 || it === undefined) return value; } };
    const key = number(), size = number();
    if ((key & 7) === 2) { fields[key >> 3] = body.toString("utf8", at, at + size); at += size; }
  }
  return { from: fields[2], space: fields[4], ...JSON.parse(fields[6] ?? "{}") };
}

function openCast({ address, port }) {
  return new Promise((done, fail) => {
    let left = Buffer.alloc(0), app = "";
    // A TV signs its own certificate, so there is no one to vouch for it. Nothing secret is sent.
    const socket = tls.connect({ host: address, port, rejectUnauthorized: false });
    const end = (error, screen) => { clearTimeout(limit); clearInterval(ask); socket.destroy(); if (error) fail(error); else done(screen); };
    const limit = setTimeout(() => end(new Error(NOT_THERE)), 25_000);
    const say = (to, space, payload) => socket.write(pack(to, space, payload));
    const ask = setInterval(() => { if (app) say(app, "youtube.mdx", { type: "getMdxSessionStatus" }); }, 1_500);
    socket.on("error", () => end(new Error(NOT_THERE)));
    socket.on("secureConnect", () => {
      say("receiver-0", "cast.tp.connection", { type: "CONNECT" });
      say("receiver-0", "cast.receiver", { type: "LAUNCH", appId: YOUTUBE, requestId: 1 });
    });
    socket.on("data", (data) => {
      left = Buffer.concat([left, data]);
      while (left.length > 4 && left.length >= 4 + left.readUInt32BE(0)) {
        const size = left.readUInt32BE(0);
        let message;
        try { message = unpack(left.subarray(4, 4 + size)); } catch { message = {}; }
        left = left.subarray(4 + size);
        if (message.type === "PING") say(message.from, "cast.tp.heartbeat", { type: "PONG" });
        if (message.type === "LAUNCH_ERROR") end(new Error("The TV couldn’t open YouTube."));
        const running = message.status?.applications?.find?.((it) => it.appId === YOUTUBE)?.transportId;
        if (running && running !== app) {
          app = running;
          say(app, "cast.tp.connection", { type: "CONNECT" });
          say(app, "youtube.mdx", { type: "getMdxSessionStatus" });
        }
        if (message.type === "mdxSessionStatus" && message.data?.screenId) end(null, message.data.screenId);
      }
    });
  });
}

const form = (fields) => ({ method: "POST", headers: { "Content-Type": "application/x-www-form-urlencoded" }, body: new URLSearchParams(fields).toString() });
const lounge = (path, fields, options = {}) => fetch(`${LOUNGE}/${path}`, { credentials: "omit", signal: AbortSignal.timeout(12_000), ...form(fields), ...options });

async function screenFor(code) {
  const answer = await lounge("pairing/get_screen", { pairing_code: code });
  return answer.ok ? (await answer.json()).screen : null;
}

async function openDial({ app }) {
  const running = await home(app).then((it) => it.text()).catch(() => { throw new Error(NOT_THERE); });
  const known = xml(running, "state") === "running" && xml(running, "screenId");
  if (known) return known;
  // The TV registers itself under this code once YouTube is open.
  const code = crypto.randomUUID();
  const answer = await home(app, { ...form({ pairingCode: code, theme: "cl" }), headers: { "Content-Type": "text/plain; charset=utf-8" }, signal: AbortSignal.timeout(20_000) }).catch(() => null);
  if (!answer?.ok) throw new Error("The TV couldn’t open YouTube.");
  for (let i = 0; i < 15; i++) {
    await wait(1_500);
    const screen = await screenFor(code).catch(() => null);
    if (screen?.screenId) return screen.screenId;
  }
  throw new Error(NOT_THERE);
}

/** The TV behind the code from YouTube's settings, for next time as well. */
async function link(code) {
  const digits = code.replace(/\D/g, "");
  const screen = digits.length >= 10 ? await screenFor(digits) : null;
  if (!screen) throw new Error("That code isn’t valid any more. Ask the TV for a new one.");
  return { id: "code:" + screen.screenId, name: screen.name || "TV", kind: "code", screen: screen.screenId };
}

// ---- The remote control

/** Connected until `close`. `tell` hears `{ video, position, duration, playing, loading, volume, ended, gone }`,
 * the fields that changed. */
async function connect(tv, tell) {
  const screen = tv.kind === "cast" ? await openCast(tv) : tv.kind === "dial" ? await openDial(tv) : tv.screen;
  const me = { device: "REMOTE_CONTROL", id: crypto.randomUUID(), name: "Musyca", app: "youtube-desktop", "mdx-version": "3" };
  let token, sid, session, last = 0, turn = 1, sent = 0, open = true, reading = null, chain = Promise.resolve();

  const sign = async () => {
    const answer = await lounge("pairing/get_lounge_token_batch", { screen_ids: screen });
    token = answer.ok ? (await answer.json()).screens?.[0]?.loungeToken : null;
    if (!token) throw new Error("This TV has to be linked again.");
  };
  const query = (more) => "bc/bind?" + new URLSearchParams({ ...me, loungeIdToken: token, VER: "8", CVER: "1", v: "2", ...(sid && { SID: sid, gsessionid: session }), ...more });
  const heard = ([number, [name, value]]) => {
    last = Math.max(last, number);
    const field = (key) => (value?.[key] === undefined || value[key] === "" ? undefined : Number(value[key]));
    if (name === "c") sid = value;
    else if (name === "S") session = value;
    else if (name === "nowPlaying" || name === "onStateChange") {
      // 1081 is an advert, which YouTube shows on TVs. Its time and length aren't the song's.
      const state = field("state"), advert = state === 1081, seconds = field("currentTime"), length = field("duration");
      tell({
        ...(value?.videoId && { video: value.videoId }), ...(!advert && seconds !== undefined && { position: seconds * 1000 }), ...(!advert && length && { duration: length * 1000 }),
        ...(state !== undefined && { playing: [1, 3, 1081].includes(state), loading: [3, 1081].includes(state), advert, ended: state === 0 }),
      });
    } else if (name === "onVolumeChanged") tell({ volume: field("volume") });
    else if (name === "loungeScreenDisconnected") finish(true);
  };
  /** The answers are pieces of JSON, each after its length. */
  const read = async (answer) => {
    let text = "";
    const decoder = new TextDecoder(), reader = answer.body.getReader();
    for (;;) {
      const { value, done } = await reader.read();
      text += value ? decoder.decode(value, { stream: true }) : "";
      for (let cut; (cut = text.indexOf("\n")) >= 0;) {
        const size = Number(text.slice(0, cut)), part = text.slice(cut + 1, cut + 1 + size);
        if (part.length < size) break;
        text = text.slice(cut + 1 + size);
        for (const event of JSON.parse(part)) heard(event);
      }
      if (done) return;
    }
  };
  const start = async () => {
    await sign();
    sid = session = undefined;
    last = sent = 0;
    const answer = await lounge(query({ RID: String(turn++) }), { count: "0" });
    if (!answer.ok) throw new Error(NOT_THERE);
    await read(answer);
    if (!sid) throw new Error(NOT_THERE);
  };
  const listen = async () => {
    for (let failures = 0; open && failures < 5;) {
      reading = new AbortController();
      const began = Date.now(), limit = setTimeout(() => reading.abort(), 120_000);
      try {
        const answer = await fetch(`${LOUNGE}/${query({ RID: "rpc", CI: "0", AID: String(last), TYPE: "xmlhttp" })}`, { credentials: "omit", signal: reading.signal });
        if (answer.ok) { await read(answer); failures = 0; } else { failures++; if (open) await start(); }
      } catch { if (Date.now() - began < 5_000) failures++; }
      clearTimeout(limit);
      if (open) await wait(failures ? 1_000 * failures : 100);
    }
    finish(true);
  };
  const finish = (lost) => {
    if (!open) return;
    open = false;
    reading?.abort();
    if (lost) tell({ gone: true });
  };
  const send = (command, fields = {}) => {
    // One after another, in the order they were asked for.
    chain = chain.then(async () => {
      if (!open) return;
      const body = () => ({ count: "1", ofs: String(sent), req0__sc: command, ...Object.fromEntries(Object.entries(fields).map(([key, value]) => ["req0_" + key, String(value)])) });
      let answer = await lounge(query({ RID: String(turn++) }), body());
      if (!answer.ok) { await start(); answer = await lounge(query({ RID: String(turn++) }), body()); }
      sent++;
      if (!answer.ok) throw new Error(NOT_THERE);
    });
    const result = chain;
    chain = chain.catch(() => {});
    return result;
  };

  await start();
  void listen();
  return {
    play: (ids, index = 0, seconds = 0) => {
      const list = ids.filter((id) => VIDEO.test(id)), at = Math.max(0, list.indexOf(ids[index]));
      // TVs take long lists badly. What follows is enough for hours.
      const from = Math.max(0, at - 5), some = list.slice(from, from + 100);
      return send("setPlaylist", { videoId: some[at - from], videoIds: some.join(","), currentIndex: at - from, currentTime: Math.floor(seconds), audioOnly: "false", listId: "" });
    },
    add: (id) => send("addVideo", { videoId: id }),
    resume: () => send("play"), pause: () => send("pause"), next: () => send("next"), previous: () => send("previous"),
    seek: (seconds) => send("seekTo", { newTime: Math.floor(seconds) }), volume: (level) => send("setVolume", { volume: Math.round(level) }),
    close: async () => {
      if (!open) return;
      const bye = lounge(query({ RID: String(turn++) }), { ui: "", TYPE: "terminate", clientDisconnectReason: "MDX_SESSION_DISCONNECT_REASON_DISCONNECTED_BY_USER" }).catch(() => {});
      finish(false);
      await bye;
    },
  };
}

module.exports = { find, link, connect };
