// scripts/update/lib/manifest.js
//
// The one reader and writer of downloaded_versions.json for the update
// scripts (S-024).
//  - A manifest that exists but does not parse is an error, never {}: the next
//    save would have written back only gameVersion and dropped every mod.
//  - Writes go to a temp file named for this process, are synced, then renamed
//    over the manifest, so two scripts never share a temp file and a reader
//    never sees half a manifest.

const crypto = require("crypto");
const fs = require("fs");
const path = require("path");
const { detectInstalledJars } = require("./jars");

class ManifestError extends Error {
  constructor(message) {
    super(message);
    this.name = "ManifestError";
  }
}

/**
 * @param {string} file
 * @param {{ missingOk?: boolean }} [opts] With missingOk a missing file reads as {}.
 */
function readManifest(file, { missingOk = false } = {}) {
  let text;
  try {
    text = fs.readFileSync(file, "utf8");
  } catch (err) {
    if (err.code === "ENOENT" && missingOk) return {};
    if (err.code === "ENOENT") throw new ManifestError(`downloaded_versions.json not found at: ${file}`);
    throw err;
  }
  try {
    const data = JSON.parse(text);
    if (!data || typeof data !== "object" || Array.isArray(data)) throw new Error("not an object");
    return data;
  } catch (err) {
    throw new ManifestError(`Could not parse downloaded_versions.json (${err.message}); fix or restore it before changing mods.`);
  }
}

function writeManifest(file, data) {
  const tmp = `${file}.${process.pid}.${crypto.randomBytes(4).toString("hex")}.tmp`;
  const fd = fs.openSync(tmp, "wx", 0o644);
  try {
    fs.writeFileSync(fd, JSON.stringify(data, null, 2), "utf8");
    fs.fsyncSync(fd);
  } finally {
    fs.closeSync(fd);
  }
  try {
    fs.renameSync(tmp, file);
  } catch (err) {
    fs.rmSync(tmp, { force: true });
    throw err;
  }
}

/**
 * One mod entry in a fixed shape. Older manifests hold a bare version id
 * string, or an object whose filename is null.
 *
 * @returns {{ versionId: string|null, filename: string|null }}
 */
function normalizeEntry(entry) {
  if (typeof entry === "string") return { versionId: entry, filename: null };
  if (!entry || typeof entry !== "object") return { versionId: null, filename: null };
  return {
    versionId: typeof entry.versionId === "string" ? entry.versionId : null,
    filename: typeof entry.filename === "string" && entry.filename ? entry.filename : null,
  };
}

/** @returns {{ key: string, versionId: string|null, filename: string|null } | null} null when the mod is not listed */
function findEntry(manifest, key) {
  const mods = manifest.mods ?? {};
  if (!Object.prototype.hasOwnProperty.call(mods, key)) return null;
  return { key, ...normalizeEntry(mods[key]) };
}

/**
 * The jar files on disk that belong to one manifest entry, in mods/ and
 * mods/disabled/.
 *
 * A recorded file name names exactly one jar. Without one the folders are
 * searched by slug, and that search also matches mods whose name starts with
 * the slug ("sodium" matches sodium-extra), so jars that another entry records
 * are left out. More than one result means the caller must not guess.
 *
 * @returns {{ file: string, dir: string, fullPath: string }[]}
 * @throws {ManifestError} when the recorded name is not a plain file name
 */
function findJars(manifest, modsDir, disabledDir, key) {
  const entry = findEntry(manifest, key);
  if (!entry) return [];
  const dirs = [modsDir, disabledDir];
  if (entry.filename) {
    try {
      require("./download").assertPlainFilename(entry.filename);
    } catch (err) {
      throw new ManifestError(`downloaded_versions.json names an unsafe file for "${key}": ${err.message}`);
    }
    return dirs
      .map((dir) => ({ file: entry.filename, dir, fullPath: path.join(dir, entry.filename) }))
      .filter((jar) => fs.existsSync(jar.fullPath));
  }
  const recordedByOthers = new Set(
    Object.entries(manifest.mods ?? {})
      .filter(([other]) => other !== key)
      .map(([, value]) => normalizeEntry(value).filename)
      .filter(Boolean),
  );
  return dirs.flatMap((dir) =>
    detectInstalledJars(dir, key)
      .filter((jar) => !recordedByOthers.has(jar.file))
      .map((jar) => ({ ...jar, dir })),
  );
}

module.exports = { readManifest, writeManifest, ManifestError, normalizeEntry, findEntry, findJars };
