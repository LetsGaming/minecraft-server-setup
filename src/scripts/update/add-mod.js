// scripts/update/add-mod.js
//
// Downloads a single mod from Modrinth, installs it into the server's mods
// directory, and registers it in downloaded_versions.json.
// Required dependencies are installed automatically.
//
// Usage:
//   node add-mod.js <slug-or-project-id> [--mcVersion=1.21.4] [--modLoader=fabric] [--versionId=abc123]
//
// mcVersion and modLoader fall back to the values in downloaded_versions.json
// when not supplied. versionId pins the install to that exact Modrinth
// build instead of resolving the newest compatible one.

const fs = require("fs");
const output = require("./lib/out");
const path = require("path");
const axios = require("axios");
// S-015: a half-open connection must not hang this script forever, least of
// all during an upgrade, with the server stopped and the lock held. File
// downloads set their own deadlines (lib/download.js).
axios.defaults.timeout = axios.defaults.timeout || 30_000;

// ── Paths ─────────────────────────────────────────────────────────────────────

const variablesPath = path.resolve(__dirname, "..", "common", "variables.txt");
const downloadedVersionsPath = path.resolve(
  __dirname,
  "..",
  "common",
  "downloaded_versions.json",
);

// ── CLI args ──────────────────────────────────────────────────────────────────

// Usage:
//   node add-mod.js <slug> [mcVersion] [modLoader]
//         [--slug=<slug>] [--mcVersion=<ver>] [--modLoader=<loader>]
//
//   slug       Modrinth slug or project ID — positional or --slug=.
//   mcVersion  Target MC version. Falls back to downloaded_versions.json.
//   modLoader  Mod loader (e.g. fabric). Falls back to downloaded_versions.json.
// Serialized with other mod changes and with restore, rollback and upgrade
// (S-024): re-runs this script under the instance's operation lock.
require("./lib/args").exitOnHelp("Usage: node add-mod.js <slug-or-project-id> [--slug=...] [--mcVersion=...] [--modLoader=...]");
require("./lib/opLock").guardModOperation();
const { readManifest, writeManifest, normalizeEntry } = require("./lib/manifest");
const { parseArgs } = require("./lib/args");
const { loadVariables } = require("./lib/variables");
const { createJsonMode } = require("./lib/json-mode");
const { safeFilenameFromUrl, downloadVerified, fileMatchesHash } = require("./lib/download");
const { pickVersion } = require("./lib/versions");
const { isXaeroSlug, applyXaeroConfig } = require("./lib/xaero");

const cliArgs = parseArgs({
  flags: { slug: null, mcVersion: null, modLoader: null, versionId: null },
  positional: ["slug", "mcVersion", "modLoader"],
});

// ── Machine-readable mode ─────────────────────────────────────────────────
//
// With --json the wrapper drives this script and needs one JSON object on
// stdout, not the human log. Rather than thread a result through every exit
// site, the human channels are silenced and, at the bottom, main() runs with
// process.exit intercepted so any exit becomes one emitted object.
const JSON_MODE = cliArgs.bool("json");
const jsonMode = createJsonMode(JSON_MODE, {
  captureErrors: true,
  silenceStdoutWrite: true,
});
const emitJson = jsonMode.emit;
function classifyError(msg) {
  if (!msg) return "error";
  if (/not found on modrinth/i.test(msg)) return "not-found";
  if (/no compatible version|no version matching/i.test(msg))
    return "no-compatible-version";
  if (/downloaded_versions\.json/i.test(msg)) return "manifest";
  return "error";
}

const slug = cliArgs.get("slug");

if (!slug) {
  if (JSON_MODE) {
    emitJson({ ok: false, error: "Missing mod slug", code: "error" });
  } else {
    console.error(
      "Usage: node add-mod.js <slug-or-project-id> [--slug=...] [--mcVersion=...] [--modLoader=...]",
    );
  }
  process.exit(1);
}

// ── Helpers ───────────────────────────────────────────────────────────────────

/** A failure whose message is meant for the person running the command. */
class InstallError extends Error {}

function readVersionsFile() {
  try {
    return readManifest(downloadedVersionsPath);
  } catch (err) {
    output.error(err.message);
    process.exit(1);
  }
}

function writeVersionsFile(data) {
  writeManifest(downloadedVersionsPath, data);
}

/**
 * Download a Modrinth file object to `targetPath`: through a temp file, size
 * capped, and verified against the sha512 Modrinth publishes.
 */
async function downloadFile(file, targetPath) {
  let announced = false;
  await downloadVerified(file.url, targetPath, {
    sha512: file.hashes?.sha512,
    sha1: file.hashes?.sha1,
    onProgress(received, total) {
      if (!total) return;
      announced = true;
      process.stdout.write(`  Downloading... ${((received / total) * 100).toFixed(1)}%\r`);
    },
  });
  if (announced) process.stdout.write("\n");
}

// ── Modrinth API ──────────────────────────────────────────────────────────────

async function resolveProject(slugOrId) {
  try {
    const res = await axios.get(
      `https://api.modrinth.com/v2/project/${encodeURIComponent(slugOrId)}`,
    );
    return res.data;
  } catch (err) {
    if (err.response?.status === 404) {
      throw new InstallError(`Mod not found on Modrinth: "${slugOrId}"`);
    }
    throw new InstallError(
      `Modrinth API error: ${err.response?.data?.description ?? err.message}`,
    );
  }
}

async function fetchCompatibleVersion(projectId, mcVersion, modLoader) {
  const res = await axios.get(
    `https://api.modrinth.com/v2/project/${encodeURIComponent(projectId)}/version`,
    { params: { game_versions: [mcVersion], loaders: [modLoader] } },
  );

  // The newest release; a beta or alpha only when the mod has no release.
  return pickVersion(res.data, mcVersion, modLoader);
}

async function fetchVersion(versionId) {
  try {
    const res = await axios.get(
      `https://api.modrinth.com/v2/version/${encodeURIComponent(versionId)}`,
    );
    return res.data;
  } catch (err) {
    if (err.response?.status === 404) {
      throw new InstallError(`Version not found on Modrinth: "${versionId}"`);
    }
    throw new InstallError(
      `Modrinth API error: ${err.response?.data?.description ?? err.message}`,
    );
  }
}

// ── Core install logic ────────────────────────────────────────────────────────

/**
 * Download and register a single mod (by slug or project ID).
 * Skips silently if already registered. Does not look at dependencies; see
 * installDependencies.
 *
 * @param {string}  slugOrId          Modrinth slug or project ID.
 * @param {string}  mcVersion
 * @param {string}  modLoader
 * @param {string}  modsDir
 * @param {object}  downloadedVersions  Mutated in-place; caller must persist.
 * @param {string}  [indent=""]         Prefix for log lines (used for deps).
 * @param {string}  [versionId]         Pin to this exact build instead of
 *                                      resolving the newest compatible one.
 * @returns {object}  The Modrinth version object if freshly installed,
 *                    { filenameUpdated: true, dependencies } if an existing
 *                    null-filename entry was patched, or
 *                    { alreadyRegistered: true, versionId }. Each result also
 *                    carries the project's id as projectId and its slug as name.
 */
async function installMod(
  slugOrId,
  mcVersion,
  modLoader,
  modsDir,
  downloadedVersions,
  indent = "",
  versionId,
) {
  // Resolve canonical slug so we can key into downloadedVersions.mods
  const project = await resolveProject(slugOrId);
  const projectId = project.id;
  const canonicalSlug = project.slug;
  const identity = { projectId, name: canonicalSlug };

  // Check by canonical slug (normal case) AND by raw project ID (handles legacy
  // entries that were registered under their project ID instead of their slug).
  const existingKey = [canonicalSlug, projectId].find((key) => downloadedVersions.mods[key] !== undefined);
  const existing = existingKey ? normalizeEntry(downloadedVersions.mods[existingKey]) : null;
  if (existing?.versionId) {
    if (existing.filename) {
      console.log(
        `${indent}Skipping "${canonicalSlug}" — already registered (${existing.versionId}).`,
      );
      return { ...identity, alreadyRegistered: true, versionId: existing.versionId };
    }

    // Registered without a file name: fetch the known version, download the
    // file if needed, and record the name.
    console.log(
      `${indent}Updating filename for "${canonicalSlug}" (${existing.versionId})...`,
    );
    const knownVersion = await fetchVersion(existing.versionId);
    const primaryFile =
      knownVersion.files.find((f) => f.primary) ?? knownVersion.files[0];
    if (!primaryFile?.url) {
      throw new InstallError(
        `No downloadable file found for "${canonicalSlug}" version ${existing.versionId}.`,
      );
    }

    const filename = safeFilenameFromUrl(primaryFile.url);
    const targetPath = path.join(modsDir, filename);

    console.log(`${indent}File      : ${filename}`);

    if (fs.existsSync(targetPath) && fileMatchesHash(targetPath, primaryFile.hashes)) {
      console.log(`${indent}File already present in mods dir and matches its published checksum.`);
    } else {
      process.stdout.write(indent);
      await downloadFile(primaryFile, targetPath);
      console.log(`${indent}Downloaded: ${filename}`);
    }

    downloadedVersions.mods[existingKey] = { versionId: existing.versionId, filename };
    writeVersionsFile(downloadedVersions);
    console.log(`${indent}Updated filename for "${canonicalSlug}" in downloaded_versions.json.`);
    return { ...identity, filenameUpdated: true, dependencies: knownVersion.dependencies ?? [] };
  }

  const version = versionId
    ? await fetchVersion(versionId)
    : await fetchCompatibleVersion(projectId, mcVersion, modLoader);
  if (!version) {
    throw new InstallError(
      versionId
        ? `Version "${versionId}" not found for "${canonicalSlug}".`
        : `No compatible version found for "${canonicalSlug}" (MC ${mcVersion}, ${modLoader}).`,
    );
  }

  const primaryFile = version.files.find((f) => f.primary) ?? version.files[0];
  if (!primaryFile?.url) {
    throw new InstallError(
      `No downloadable file found for "${canonicalSlug}" version ${version.id}.`,
    );
  }

  const filename = safeFilenameFromUrl(primaryFile.url);
  const targetPath = path.join(modsDir, filename);

  console.log(`${indent}Version   : ${version.name} (${version.id})`);
  console.log(`${indent}File      : ${filename}`);
  console.log(`${indent}Published : ${version.date_published}`);

  // A file with that name may be anything; it is registered only when it is the
  // build Modrinth lists, otherwise it is replaced by a verified download.
  if (fs.existsSync(targetPath) && fileMatchesHash(targetPath, primaryFile.hashes)) {
    console.log(`${indent}File already present in mods dir — skipping download.`);
  } else {
    process.stdout.write(indent); // align the progress line with the rest
    await downloadFile(primaryFile, targetPath);
    console.log(`${indent}Downloaded: ${filename}`);
  }

  downloadedVersions.mods[canonicalSlug] = {
    versionId: version.id,
    filename,
  };
  writeVersionsFile(downloadedVersions);

  console.log(`${indent}Registered "${canonicalSlug}" in downloaded_versions.json.`);
  if (isXaeroSlug(canonicalSlug)) {
    await applyXaeroConfig(variablesPath, path.dirname(modsDir));
  }

  return { ...version, ...identity };
}

const requiredIds = (version) =>
  (version?.dependencies ?? [])
    .filter((d) => d.dependency_type === "required" && d.project_id)
    .map((d) => d.project_id);

/** The version a registered mod has, or null when it cannot be looked up. */
async function fetchRegisteredVersion(versionId) {
  try {
    return await fetchVersion(versionId);
  } catch {
    return null;
  }
}

/**
 * Install every required dependency of `rootVersion`, and theirs in turn. Each
 * project is handled once, so a dependency cycle ends.
 */
async function installDependencies(rootVersion, mcVersion, modLoader, modsDir, downloadedVersions) {
  const visited = new Set([rootVersion.projectId]);
  const queue = [];
  const enqueue = (version, chain) => {
    for (const projectId of requiredIds(version)) {
      if (visited.has(projectId)) continue;
      visited.add(projectId);
      queue.push({ projectId, chain });
    }
  };

  enqueue(rootVersion, [rootVersion.name]);
  if (!queue.length) return;

  console.log("Installing required dependencies...\n");

  while (queue.length) {
    const { projectId, chain } = queue.shift();
    let name = projectId;
    try {
      name = (await resolveProject(projectId)).slug;

      // Skip only if already registered AND the file is known. If filename is
      // null, fall through to installMod so it can patch the entry.
      const entry = downloadedVersions.mods[name] ?? downloadedVersions.mods[projectId];
      let version;
      if (entry !== undefined && entry?.filename !== null) {
        console.log(`  [dep] "${name}": already registered, skipping.`);
        version = { alreadyRegistered: true, versionId: normalizeEntry(entry).versionId };
      } else {
        console.log(`  [dep] Adding: ${name}`);
        version = await installMod(projectId, mcVersion, modLoader, modsDir, downloadedVersions, "  [dep]   ");
        console.log();
      }

      if (version.alreadyRegistered && version.versionId) {
        version = await fetchRegisteredVersion(version.versionId);
        if (!version) console.log(`  [dep] "${name}": its registered version could not be fetched; its dependencies were not checked.`);
      }
      enqueue(version, [...chain, name]);
    } catch (err) {
      throw new InstallError(
        `Could not install a required dependency (${[...chain, name].join(" -> ")}, each needs the next): ` +
          `${err.message} Fix the cause, then run add-mod.js ${chain[0]} again.`,
      );
    }
  }

  console.log("All dependencies installed.\n");
}

// ── Main ──────────────────────────────────────────────────────────────────────

async function main() {
  // ── Resolve config ──────────────────────────────────────────────────────────
  const vars = loadVariables(variablesPath, { optional: true });
  const downloadedVersions = readVersionsFile();
  downloadedVersions.mods ??= {};

  const versionId = cliArgs.get("versionId");
  const mcVersion = cliArgs.get("mcVersion") ?? downloadedVersions.gameVersion;
  const modLoader = cliArgs.get("modLoader") ?? downloadedVersions.modLoader;

  // versionId pins the exact build, so resolving by mcVersion/modLoader is
  // skipped for the requested mod — but dependencies still need both to
  // resolve their own compatible builds.
  if (!versionId && !mcVersion) {
    output.error(
      "Minecraft version unknown. Pass --mcVersion=... or ensure gameVersion is set in downloaded_versions.json.",
    );
    process.exit(1);
  }
  if (!versionId && !modLoader) {
    output.error(
      "Mod loader unknown. Pass --modLoader=... or ensure modLoader is set in downloaded_versions.json.",
    );
    process.exit(1);
  }

  const serverPath = vars.SERVER_PATH;
  if (!serverPath || !fs.existsSync(serverPath)) {
    output.error(`Invalid SERVER_PATH: "${serverPath}"`);
    process.exit(1);
  }

  const modsDir = path.join(serverPath, "mods");
  fs.mkdirSync(modsDir, { recursive: true });

  console.log(`\nAdding mod: ${slug}`);
  console.log(`  MC version : ${mcVersion ?? "(pinned to versionId)"}`);
  console.log(`  Mod loader : ${modLoader ?? "(pinned to versionId)"}`);
  console.log(`  Mods dir   : ${modsDir}\n`);
  if (versionId) console.log(`  Version ID : ${versionId}\n`);

  // ── Install the requested mod ────────────────────────────────────────────────
  let version = await installMod(
    slug,
    mcVersion,
    modLoader,
    modsDir,
    downloadedVersions,
    "",
    versionId,
  );

  // The mod is registered before its dependencies are installed, so an earlier
  // run may have left it without them: an already registered mod still gets its
  // required dependencies checked and installed.
  if (version.alreadyRegistered) {
    console.log("Checking that its required dependencies are installed...");
    const registered = await fetchRegisteredVersion(version.versionId);
    if (!registered) {
      console.log("Its registered version could not be fetched; dependencies not checked.");
      process.exit(0);
    }
    version = { ...registered, projectId: version.projectId, name: version.name };
  }

  console.log("\nDone.\n");

  await installDependencies(version, mcVersion, modLoader, modsDir, downloadedVersions);
}

if (!JSON_MODE) {
  main().catch((err) => {
    output.error(err instanceof InstallError ? err.message : `Fatal: ${err.message}`);
    process.exit(1);
  });
} else {
  // Intercept exits so the many `process.exit(1)` sites inside the helpers
  // become one emitted object. exit(0) is a success that had nothing to do
  // (already registered); anything else is a handled failure.
  const _realExit = process.exit.bind(process);
  process.exit = (code = 0) => {
    const e = new Error(jsonMode.lastError() || "exit");
    e.__exit = code;
    throw e;
  };
  main()
    .then(() => emitJson({ ok: true, slug }))
    .catch((e) => {
      if (e instanceof InstallError) output.error(e.message);
      if (e && e.__exit === 0) {
        emitJson({ ok: true, slug });
        return;
      }
      emitJson({
        ok: false,
        error: jsonMode.lastError() || e.message,
        code: classifyError(jsonMode.lastError() || e.message),
      });
      _realExit(1);
    });
}