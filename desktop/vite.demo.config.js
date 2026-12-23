import base from "./vite.config.js";

/** The live demo inside the website: the app's own screens with eight songs of its own. */
export default {
  ...base, base: "./",
  build: { ...base.build, target: "es2022", outDir: "../website/demo", emptyOutDir: false, assetsDir: "app", rollupOptions: { input: "demo.html" } },
};
