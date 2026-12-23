import react from "@vitejs/plugin-react";
import { defineConfig } from "vite";
import about from "./package.json" with { type: "json" };

export default defineConfig({
  plugins: [react()],
  base: "/",
  define: { __VERSION__: JSON.stringify(about.version) },
  assetsInclude: ["**/*.flac"],
  // The launch shape is shared with the website and the phone apps.
  server: { fs: { allow: [".."] }, port: 5199, strictPort: true, host: "127.0.0.1" },
  build: { target: "chrome140", chunkSizeWarningLimit: 900, license: { fileName: "licences.md" } },
});
