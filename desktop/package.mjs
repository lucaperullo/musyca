// Makes the installers: node package.mjs [windows|linux] [x64|arm64]. Without arguments, all that have
// an engine in ../engine/out. Works on Windows, Linux and macOS.
import { existsSync, readdirSync, renameSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { Arch, build, Platform } from "electron-builder";

const [system, only] = process.argv.slice(2), root = fileURLToPath(new URL(".", import.meta.url));
for (const [name, platform, os] of [["windows", Platform.WINDOWS, "win"], ["linux", Platform.LINUX, "linux"]]) {
  for (const arch of ["x64", "arm64"]) {
    if ((system && system !== name) || (only && only !== arch)) continue;
    if (!existsSync(`${root}../engine/out/${os}-${arch}`)) { console.log(`No engine for ${name} ${arch}, skipped`); continue; }
    await build({ targets: platform.createTarget(undefined, Arch[arch]), projectDir: root, publish: "never" });
  }
}
// Every kind of package has its own word for the processor. The website uses one.
for (const file of readdirSync(root + "out")) {
  const name = file.replace(/x86_64|amd64/, "x64").replace("aarch64", "arm64");
  if (file.startsWith("Musyca-linux-") && name !== file) renameSync(root + "out/" + file, root + "out/" + name);
}
