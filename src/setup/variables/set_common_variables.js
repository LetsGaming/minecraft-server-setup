const path = require("path");
const fs = require("fs");
const loadVariables = require("../common/loadVariables");

const { KEYS, valueAt } = require("../common/schema");

const vars = loadVariables();
const { TARGET_DIR_NAME, INSTANCE_NAME, BACKUPS } = vars;

// Construct paths
const BASE_DIR = path.join(process.env.MAIN_DIR, TARGET_DIR_NAME);
const serverPath = path.join(BASE_DIR, "instances", INSTANCE_NAME);
const variablesFilePath = path.resolve(
  __dirname,
  "..",
  "..",
  "scripts",
  "common",
  "variables.txt",
);

let backupsPath = BACKUPS.BACKUPS_PATH;
if (backupsPath === "none") {
  backupsPath = path.join(BASE_DIR, "backups", INSTANCE_NAME);
}

// variables.txt is consumed by the bash runtime via `source`, so any value
// embedded in a KEY="value" line is interpreted by the shell. Without escaping,
// a value containing " ` $ or \ becomes live shell code at source time
// (e.g. an RCON password of `x"; rm -rf ~; echo "` would execute). We keep the
// outer double-quote format (the api-server parser and `cut -d'"'` consumers
// depend on it) and backslash-escape exactly the four characters that are
// special inside a double-quoted shell string. Newlines are collapsed since a
// KEY="value" line must stay on one line.
function shDquote(value) {
  return String(value)
    .replace(/\\/g, "\\\\")
    .replace(/"/g, '\\"')
    .replace(/\$/g, "\\$")
    .replace(/`/g, "\\`")
    .replace(/\r?\n/g, " ");
}
const q = (v) => `"${shDquote(v)}"`;

/** A list is one space-separated line; a key left out gets the schema's default. */
function lineFor(entry, value) {
  return `${entry.txt}=${q(Array.isArray(value) ? value.join(" ") : value)}`;
}

function withDefault(entry) {
  const value = valueAt(vars, entry.path);
  if (entry.default === undefined) return value;
  // A switch that is on by default only goes off with an explicit false.
  if (entry.default === true) return value !== false;
  return value || entry.default;
}

const written = KEYS.filter((e) => e.txt);
const isMirror = (e) => e.path.startsWith("MIRROR.");

// Build variables content
const lines = [`USER=${q(process.env.USER)}`];
for (const entry of written.filter((e) => !e.optional && !isMirror(e))) {
  const value = entry.txt === "BACKUPS_PATH" ? backupsPath : withDefault(entry);
  lines.push(lineFor(entry, value));
  if (entry.txt === "INSTANCE_NAME") lines.push(`SERVER_PATH=${q(serverPath)}`);
}

// Optional backup tuning keys are written only when set; the shell scripts
// default the rest, so an older variables.txt keeps working unchanged.
const addIfSet = (entry) => {
  const value = valueAt(vars, entry.path);
  if (value !== undefined) lines.push(lineFor(entry, value));
};
written.filter((e) => e.optional).forEach(addIfSet);

// The optional mirror: written only when it is switched on, so an install that
// never heard of it gets the same variables.txt as before. mirror.sh setup keeps
// its own managed block in the same file; whichever comes last wins.
if (vars.MIRROR?.ENABLED === true) written.filter(isMirror).forEach(addIfSet);

const variablesContent = lines.join("\n");

// Ensure directory exists
const dir = path.dirname(variablesFilePath);
if (!fs.existsSync(dir)) {
  fs.mkdirSync(dir, { recursive: true });
}

fs.writeFileSync(variablesFilePath, variablesContent, { mode: 0o600 });
// Re-assert mode in case the file pre-existed with looser perms (writeFileSync
// does not chmod an existing file).
fs.chmodSync(variablesFilePath, 0o600);
console.log(`Variables written to ${variablesFilePath}`);
