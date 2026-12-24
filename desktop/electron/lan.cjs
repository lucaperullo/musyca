// Questions to everyone in the same network, and the answers of the services in it.
"use strict";

const dgram = require("node:dgram");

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

/** Every service of this kind that answers: its facts, address and port. */
function services(kind, add, ms) {
  const labels = (kind + ".local").split(".").flatMap((it) => [it.length, ...Buffer.from(it)]);
  const question = Buffer.from([0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, ...labels, 0, 0, 12, 0x80, 1]);
  return shout(5353, "224.0.0.251", [question], (data, address) => {
    const all = records(data), one = (type) => all.filter((it) => it.type === type && it.owner.endsWith(kind + ".local"));
    for (const place of one(33)) {
      const text = one(16).find((it) => it.owner === place.owner)?.text;
      if (text) add({ text, address, port: place.port });
    }
  }, ms);
}

module.exports = { shout, services };
