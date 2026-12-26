const path = require("path");
const output = require("../../scripts/update/lib/out");
const fs = require("fs");

const { key, keysIn, valueAt, WEBHOOK_EVENTS: KNOWN_WEBHOOK_EVENTS } = require("./schema");

/** Placeholders shipped in variables.example.json; never a real key. */
const EXAMPLE_API_KEYS = ["replace-with-a-long-random-secret"];
/** The order of checks where it differs from the schema: it decides which of two errors is reported. */
const CHECK_ORDER = {
  MIRROR: [
    "ENABLED", "ROLE", "REMOTE", "SSH_PORT", "SOURCE_MODE", "DIMS", "EXPORT_AT", "PULL_AT", "PARITY",
    "BWLIMIT_KIB", "MAX_SNAPSHOT_GB", "MIN_REGION_RATIO_PCT", "EXTRAS", "SYNC_MODS", "EXPORT_MODS",
    "PERMISSIONS", "KEEP_SNAPSHOTS",
  ],
  "JAVA.SERVER": ["MAX_PLAYERS", "MOTD", "WHITELIST", "SEED"],
};
/** Optional BACKUPS keys are checked type by type. */
const OPTIONAL_TYPE_ORDER = ["integer", "enum", "boolean", "words"];

function inCheckOrder(section) {
  const order = CHECK_ORDER[section] || [];
  const rank = (e) => {
    const i = order.indexOf(e.path.slice(section.length + 1));
    return i === -1 ? order.length : i;
  };
  return keysIn(section).sort((a, b) => rank(a) - rank(b));
}

function isValid(entry, value) {
  if (entry.valid) return entry.valid(value);
  if (entry.pattern) return entry.pattern.test(String(value));
  const inRange = () => !(value < entry.min) && !(value > entry.max);
  switch (entry.type) {
    case "boolean":
      return typeof value === "boolean";
    case "integer":
      return Number.isInteger(value) && inRange();
    case "number":
      return typeof value === "number" && inRange();
    case "enum":
      return entry.values.includes(value);
    case "list":
      return Array.isArray(value);
    case "strings":
      return Array.isArray(value) && value.every((item) => typeof item === "string");
    default:
      return typeof value === "string";
  }
}

function message(entry, value) {
  if (typeof entry.error === "function") return entry.error(value);
  if (entry.error) return entry.error;
  const when = entry.optional ? " when set" : "";
  switch (entry.type) {
    case "boolean":
      return `${entry.path} must be ${entry.optional ? "true or false when set" : "a boolean"}.`;
    case "integer":
      return entry.max === undefined
        ? `${entry.path} must be a whole number of at least ${entry.min}${when}.`
        : `${entry.path} must be a whole number between ${entry.min} and ${entry.max}${when}.`;
    case "enum":
      return `${entry.path} must be one of ${entry.values.slice(0, -1).join(", ")} or ${entry.values.at(-1)}${when}.`;
    case "words":
      return `${entry.path} must be a string of space-separated names${when}.`;
    default:
      return `${entry.path} must be a ${entry.type}${when}.`;
  }
}

/** Checks one key against its limits; `section` is the object it lives in. */
function check(entry, section) {
  const value = section[entry.path.slice(entry.path.lastIndexOf(".") + 1)];
  const skipped =
    entry.unchecked ||
    (value === undefined && !entry.required) ||
    (entry.skip === "empty" && value === "") ||
    (entry.skip === "falsy" && !value);
  if (!skipped && !isValid(entry, value)) throw new Error(message(entry, value));
  if (entry.requiredIf?.(section) && !value) throw new Error(entry.requiredError);
}

function checkSection(path, section) {
  for (const entry of inCheckOrder(path)) check(entry, section);
}

function loadVariables() {
  const variablesPath = path.resolve(__dirname, "..", "..", "..", "variables.json");
  if (!fs.existsSync(variablesPath)) {
    throw new Error(`Missing variables.json at expected path: ${variablesPath}`);
  }

  const data = JSON.parse(fs.readFileSync(variablesPath, "utf-8"));

  // ── Root structure ──
  const requiredVars = ["INSTANCE_NAME", "TARGET_DIR_NAME", "BACKUPS", "JAVA"];
  for (const key of requiredVars) {
    if (!data[key]) {
      throw new Error(`Missing required variable: ${key}`);
    }
  }

  // Both names end up in file names, systemd units and screen sessions, and "."
  // or ".." as TARGET_DIR_NAME would make $HOME or its parent the root.
  check(key("INSTANCE_NAME"), data);
  check(key("TARGET_DIR_NAME"), data);

  // ── BACKUPS ──
  const backups = data.BACKUPS;
  const backupKeys = keysIn("BACKUPS");
  const typeRank = (e) => {
    const i = OPTIONAL_TYPE_ORDER.indexOf(e.type);
    return i === -1 ? OPTIONAL_TYPE_ORDER.length : i;
  };
  for (const entry of backupKeys.filter((e) => !e.optional)) check(entry, backups);
  for (const entry of backupKeys.filter((e) => e.optional).sort((a, b) => typeRank(a) - typeRank(b))) check(entry, backups);

  // ── API_SERVER (optional) ──
  if (data.API_SERVER) {
    const api = data.API_SERVER;
    checkSection("API_SERVER", api);
    // The example's placeholder is 33 characters, so the length check
    // let an install run with a key printed in this repository.
    if (api.ENABLED && api.API_KEY && EXAMPLE_API_KEYS.includes(api.API_KEY)) {
      throw new Error(
        "API_SERVER.API_KEY is still the example's placeholder. Generate a real one with: openssl rand -hex 32",
      );
    }
    if (api.ENABLED && api.API_KEY && api.API_KEY.length < 32) {
      throw new Error(
        `API_SERVER.API_KEY is ${api.API_KEY.length} characters; the API wrapper refuses to start with fewer than 32. Generate one with: openssl rand -hex 32`,
      );
    }
  }

  // ── SERVER_CONTROL (optional) ──
  if (data.SERVER_CONTROL) checkSection("SERVER_CONTROL", data.SERVER_CONTROL);

  // ── NOTIFICATIONS (optional) ──
  if (data.NOTIFICATIONS) {
    const notif = data.NOTIFICATIONS;
    checkSection("NOTIFICATIONS", notif);
    for (const event of notif.WEBHOOK_EVENTS || []) {
      if (!KNOWN_WEBHOOK_EVENTS.includes(event)) {
        output.warn(
          `NOTIFICATIONS.WEBHOOK_EVENTS lists "${event}", which no script sends.
` +
          `       Known events: ${KNOWN_WEBHOOK_EVENTS.join(", ")}.`
        );
      }
    }
  }

  // ── RESTART_SCHEDULE (optional) ──
  if (data.RESTART_SCHEDULE) checkSection("RESTART_SCHEDULE", data.RESTART_SCHEDULE);

  // ── MIRROR (optional; nothing else depends on it) ──
  if (data.MIRROR) {
    const mirror = data.MIRROR;
    if (typeof mirror !== "object" || Array.isArray(mirror)) throw new Error("MIRROR must be an object.");
    checkSection("MIRROR", mirror);
  }

  // ── JAVA.SERVER ──
  const javaConfig = data.JAVA;
  if (!javaConfig.SERVER) {
    throw new Error('Missing "SERVER" configuration under "JAVA"');
  }

  for (const entry of inCheckOrder("JAVA.SERVER").filter((e) => e.required)) {
    if (valueAt(data, entry.path) === undefined) {
      throw new Error(`Missing required server property: ${entry.path}`);
    }
  }
  checkSection("JAVA.SERVER", javaConfig.SERVER);
  check(key("JAVA.SERVER.VANILLA.MODS.EXCLUDE"), javaConfig.SERVER.VANILLA?.MODS || {});

  // ── JAVA_ARGS_CONFIG ──
  const javaArgsConfig = javaConfig.JAVA_ARGS_CONFIG;
  if (!javaArgsConfig) {
    throw new Error('Missing "JAVA_ARGS_CONFIG" under "JAVA"');
  }

  const javaArgKeys = keysIn("JAVA.JAVA_ARGS_CONFIG");
  for (const entry of javaArgKeys.filter((e) => e.required)) {
    if (valueAt(data, entry.path) === undefined) {
      throw new Error(`Missing required property: ${entry.path}`);
    }
  }

  // Validate memory format
  for (const entry of javaArgKeys.filter((e) => e.required && e.type === "string")) check(entry, javaArgsConfig);

  // Validate configured heap against available system memory (Linux only).
  // A maxMemory larger than MemAvailable causes the JVM to fail at startup
  // with a cryptic native OOM error. We warn here so the operator can adjust
  // the value before the server launch attempt.
  if (process.platform === "linux") {
    try {
      const memInfoRaw = require("fs").readFileSync("/proc/meminfo", "utf-8");
      const match = memInfoRaw.match(/^MemAvailable:\s+(\d+)\s+kB/m);
      if (match) {
        const availableKb  = parseInt(match[1], 10);
        const availableMb  = Math.floor(availableKb / 1024);

        // Convert configured maxMemory to MB for comparison
        const maxMemStr    = javaArgsConfig.maxMemory.toUpperCase();
        const maxMemVal    = parseInt(maxMemStr, 10);
        const maxMemMb     = maxMemStr.endsWith("G") ? maxMemVal * 1024
                          : maxMemStr.endsWith("M") ? maxMemVal
                          : Math.floor(maxMemVal / 1024);

        if (maxMemMb > availableMb) {
          output.warn(
            `JAVA.JAVA_ARGS_CONFIG.maxMemory (${javaArgsConfig.maxMemory}) exceeds ` +
            `available system memory (${availableMb} MB free). ` +
            "The JVM will likely fail to start. Lower maxMemory in variables.json."
          );
        }
      }
    } catch {
      // /proc/meminfo unavailable: skip the check silently
    }
  }

  // Validate GC choice, then the block of the chosen one
  check(key("JAVA.JAVA_ARGS_CONFIG.garbageCollector"), javaArgsConfig);
  const gcConfig = javaArgsConfig.garbageCollector;
  const gcArgs = javaArgsConfig[gcConfig];
  if (!gcArgs) {
    throw new Error(`Missing "${gcConfig}" configuration under "JAVA_ARGS_CONFIG"`);
  }
  for (const entry of keysIn(`JAVA.JAVA_ARGS_CONFIG.${gcConfig}`)) {
    if (valueAt(data, entry.path) === undefined) {
      throw new Error(`Missing required property: ${entry.path}`);
    }
  }

  // Validate miscFlags
  check(key("JAVA.JAVA_ARGS_CONFIG.miscFlags"), javaArgsConfig);

  return data;
}

module.exports = loadVariables;
module.exports.KNOWN_WEBHOOK_EVENTS = KNOWN_WEBHOOK_EVENTS;
