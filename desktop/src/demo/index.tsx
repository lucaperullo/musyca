import { bridge, engine, files } from "./bridge";
import "./demo.css";

// Safari has no moments of rest to offer, so there "soon" has to do.
window.requestIdleCallback ??= (run) => setTimeout(() => run({ didTimeout: false, timeRemaining: () => 8 }), 60) as unknown as number;
window.cancelIdleCallback ??= (id) => clearTimeout(id);

// The page shows the app twice. Starting a song in one pauses the other, if it can be heard.
const others = new BroadcastChannel("musyca"), me = Math.random();
let sounding = false;
const heard = () => (window as { musycaShow?: { heard: boolean } }).musycaShow?.heard ?? true;
bridge.playing = (value) => { if (value && !sounding && heard()) others.postMessage(me); sounding = value && heard(); };
others.onmessage = async () => { const { app } = await import("../app"); if (app.playing && heard()) app.toggle(); };

Object.assign(window, { musyca: bridge, musycaFiles: files });
// The whole app, or only its parts laid out over a wall of records.
if (location.search === "?parts") { engine.muted = false; void import("./Parts"); } else void import("../main").then(() => import("./show"));
