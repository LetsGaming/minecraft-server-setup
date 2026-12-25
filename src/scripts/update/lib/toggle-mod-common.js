// scripts/update/lib/toggle-mod-common.js
//
// Shared logic for toggle-mod.js. Whether a mod is enabled is decided only by
// where its jar sits on disk (mods/ or mods/disabled/), not by a flag in
// downloaded_versions.json, because a location cannot drift from itself the
// way a flag mirroring it could. The manifest only resolves a slug to its jar
// (lib/manifest.js findJars).

const fs = require("fs");
const path = require("path");
const { loadVariables } = require("./variables");
const manifest = require("./manifest");

const variablesPath = path.resolve(__dirname, "..", "..", "common", "variables.txt");
const downloadedVersionsPath = path.resolve(
  __dirname,
  "..",
  "..",
  "common",
  "downloaded_versions.json",
);

/** Resolve SERVER_PATH and derive the enabled/disabled mod directories. */
function resolveDirs() {
  const vars = loadVariables(variablesPath, { optional: true });
  const serverPath = vars.SERVER_PATH;
  if (!serverPath || !fs.existsSync(serverPath)) {
    throw Object.assign(new Error(`Invalid SERVER_PATH: "${serverPath}"`), {
      code: "error",
    });
  }
  const modsDir = path.join(serverPath, "mods");
  const disabledDir = path.join(modsDir, "disabled");
  return { modsDir, disabledDir };
}

function readManifest() {
  let downloadedVersions;
  try {
    downloadedVersions = manifest.readManifest(downloadedVersionsPath);
  } catch (err) {
    throw Object.assign(err, { code: "manifest" });
  }
  downloadedVersions.mods ??= {};
  return downloadedVersions;
}

/**
 * Resolve a slug to its manifest key + recorded filename (if any). Throws
 * with `code: "not-installed"` when the slug isn't in the manifest at all.
 */
function resolveEntry(downloadedVersions, slug) {
  const entry = manifest.findEntry(downloadedVersions, slug);
  if (!entry) {
    throw Object.assign(new Error(`Mod "${slug}" is not installed.`), {
      code: "not-installed",
    });
  }
  return { key: entry.key, recordedFilename: entry.filename };
}

/**
 * Where a mod's jar currently sits, or null when the manifest lists the mod
 * but no matching file is on disk (a broken state this script cannot fix).
 */
function locateJar(downloadedVersions, modsDir, disabledDir, key) {
  let jars;
  try {
    jars = manifest.findJars(downloadedVersions, modsDir, disabledDir, key);
  } catch (err) {
    throw Object.assign(err, { code: "manifest" });
  }
  if (jars.length === 0) return null;
  const jar = jars[0];
  return { filename: jar.file, enabled: jar.dir === modsDir, currentPath: jar.fullPath };
}

module.exports = {
  resolveDirs,
  readManifest,
  resolveEntry,
  locateJar,
};
