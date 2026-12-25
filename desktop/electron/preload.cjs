"use strict";
const { contextBridge, ipcRenderer, webFrame } = require("electron");

// On a big screen everything grows with the window, in small steps, up to two fifths larger.
let scale = webFrame.getZoomFactor();
function fit() {
  const now = webFrame.getZoomFactor(), room = Math.min((innerWidth * now) / 1440, (innerHeight * now) / 860);
  const next = Math.round(Math.min(1.4, Math.max(1, room)) * 20) / 20;
  if (Math.abs(next - now) > 0.01) webFrame.setZoomFactor(next);
  if (next !== scale) { scale = next; ipcRenderer.send("scale", next); }
}
addEventListener("resize", fit);
addEventListener("DOMContentLoaded", fit);

const ask = (name) => (...values) => ipcRenderer.invoke(name, ...values);
const hear = (name) => (callback) => { ipcRenderer.on(name, (_, ...values) => callback(...values)); };
contextBridge.exposeInMainWorld("musyca", {
  ...Object.fromEntries([
    "start", "remember", "import", "lyricsFile", "forgetSong", "search", "neighbours", "podcasts", "show", "lyrics", "share",
    "tvFind", "tvLink", "tvConnect", "tvDo",
    "pair", "homeLook", "frame", "homeJoin", "forgetHome", "control", "homePut", "homeSongs", "homeCues", "homeSave", "homeHearts", "homePlaylists",
    "updateLook", "updateFetch", "updateInstall", "updatePage",
  ].map((name) => [name, ask(name)])),
  /** The singer of a song can be turned down */
  singer: true,
  core: (command) => ipcRenderer.send("core", command),
  playing: (value, title) => ipcRenderer.send("playing", value, title),
  onCore: hear("core"), onCommand: hear("command"), onTV: hear("tv"), onImporting: hear("importing"), onUpdate: hear("update"),
});
