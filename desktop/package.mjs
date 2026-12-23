// Makes the installers: node package.mjs [windows|linux] [x64|arm64]. Without arguments, all that have
// an engine in ../engine/out. Works on Windows, Linux and macOS.
//
// node package.mjs store makes the packages for the Microsoft Store, on Windows only. Microsoft signs what
// the Store hands out, so Windows doesn't warn about it. Partner Center gives the app the three names:
// STORE_IDENTITY (Package/Identity/Name), STORE_PUBLISHER (CN=...) and STORE_PUBLISHER_NAME.
import { existsSync, readdirSync, renameSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { Arch, build, Platform } from "electron-builder";

const [system, only] = process.argv.slice(2), root = fileURLToPath(new URL(".", import.meta.url));
if (system === "store") {
  const { STORE_IDENTITY: identityName, STORE_PUBLISHER: publisher, STORE_PUBLISHER_NAME: publisherDisplayName } = process.env;
  if (!identityName || !publisher || !publisherDisplayName) throw new Error("Set STORE_IDENTITY, STORE_PUBLISHER and STORE_PUBLISHER_NAME first.");
  const appx = {
    identityName, publisher, publisherDisplayName, applicationId: "Musyca", displayName: "Musyca", backgroundColor: "transparent",
    languages: ["en-US"], minVersion: "10.0.17763.0", maxVersionTested: "10.0.26100.0", artifactName: "Musyca-store-${arch}.${ext}",
  };
  for (const arch of ["x64", "arm64"])
    await build({ targets: Platform.WINDOWS.createTarget("appx", Arch[arch]), projectDir: root, publish: "never", config: { appx } });
  process.exit(0);
}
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
