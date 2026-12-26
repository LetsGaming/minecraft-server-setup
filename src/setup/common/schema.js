"use strict";

/**
 * Every key of variables.json, defined once. loadVariables.js validates from
 * this list, the writers and migrate.sh take names and defaults from it, and
 * generateConfigDocs.js turns it into docs/configuration.md.
 *
 * The array order is the line order of variables.txt and server.properties.
 *
 * Fields of an entry:
 *   path            dot path in variables.json
 *   type            boolean, integer, number, string, enum, list, strings
 *                   (list of strings) or words (space-separated string)
 *   description     one line for admins
 *   txt             name in variables.txt, if it is written there
 *   default         what setup uses when the key is left out
 *   runtimeDefault  docs only: the default the reading script applies itself
 *   required        the key must be there
 *   optional        written to variables.txt only when set
 *   min, max, values, pattern, valid(value)   limits
 *   skip            "empty" or "falsy": such a value is not checked
 *   unchecked       no validation
 *   requiredIf(section), requiredError        needed depending on other keys
 *   error           message (or function of the value) replacing the generic one
 *   property        name in server.properties; propertyValue(value) maps it
 *   jvm             Java flag; for a boolean the whole flag. experimental flags
 *                   come first, behind -XX:+UnlockExperimentalVMOptions
 *   migrate         false: migrate.sh does not append it to an old variables.txt
 *   notInExample    left out of variables.example.json
 *   exampleDiffers  variables.example.json shows another value than the default
 */

const NAME = /^[a-zA-Z0-9_-]+$/;
const MEMORY = /^\d+[GMK]$/i;
const TIME = /^([01]\d|2[0-3]):[0-5]\d$/;
const DIMENSIONS = ["minecraft/overworld", "minecraft/the_nether", "minecraft/the_end"];
const NOT_MIRROR_EXTRAS =
  /^(dimensions|players|playerdata|advancements|stats|data|datapacks|region|entities|poi|dimensional-inventories|level\.dat.*|session\.lock|\.|\.\.)$/;

/** Every event the scripts send. */
const WEBHOOK_EVENTS = [
  "backup_complete",
  "backup_failed",
  "backup_skipped",
  "server_start",
  "server_start_failed",
  "server_stop",
  "server_restart",
  "server_crash_loop",
  "rollback_start",
  "rollback_complete",
  "update_start",
  "update_complete",
  "update_failed",
  "storage_warning",
  "mirror_export_failed",
  "mirror_sync_complete",
  "mirror_sync_failed",
];

// ── Shapes that several keys share ──

const nameKey = (path, description) => ({
  path,
  type: "string",
  required: true,
  pattern: NAME,
  error: `${path} must only contain letters, numbers, hyphens, and underscores.`,
  description,
});

const retention = (tier, description) => ({
  path: `BACKUPS.MAX_${tier}_BACKUPS`,
  type: "integer",
  min: 0,
  required: true,
  txt: `MAX_${tier}_BACKUPS`,
  error: `BACKUPS.MAX_${tier}_BACKUPS must be a non-negative whole number.`,
  description,
});

/** An optional BACKUPS key: the same name in variables.txt, the default lives in the backup scripts. */
const tuning = (name, type, runtimeDefault, description, limits = {}) => ({
  path: `BACKUPS.${name}`,
  type,
  txt: name,
  optional: true,
  runtimeDefault,
  description,
  ...limits,
});

/** A MIRROR key: written to variables.txt as MIRROR_<name> when the mirror is on. */
const mirror = (name, type, description, rest = {}) => ({
  path: `MIRROR.${name}`,
  type,
  txt: `MIRROR_${name}`,
  notInExample: true,
  description,
  ...rest,
});

const wholeNumberFromZero = (name) => ({ min: 0, error: `MIRROR.${name} must be a whole number of 0 or more.` });

const clockTime = (name) => ({ pattern: TIME, error: `MIRROR.${name} must be a time as HH:MM.` });

const serverKey = (name, type, description, rest = {}) => ({
  path: `JAVA.SERVER.${name}`,
  type,
  required: true,
  description,
  ...rest,
});

const vanillaKey = (name, type, description, rest = {}) => ({
  path: `JAVA.SERVER.VANILLA.${name}`,
  type,
  unchecked: true,
  description,
  ...rest,
});

const javaArg = (name, type, description, rest = {}) => ({
  path: `JAVA.JAVA_ARGS_CONFIG.${name}`,
  type,
  description,
  ...rest,
});

const memory = (name, jvm, description) =>
  javaArg(name, "string", description, {
    required: true,
    pattern: MEMORY,
    jvm,
    error: (value) => `JAVA.JAVA_ARGS_CONFIG.${name} must match format like "12G", "512M", "1024K". Got: "${value}"`,
  });

/** A key of the g1gc or zgc block; it must be present when that collector is chosen. */
const gcKey = (gc, name, type, jvm, description, rest = {}) =>
  javaArg(`${gc}.${name}`, type, description, { jvm, unchecked: true, ...rest });

const KEYS = [
  { ...nameKey("INSTANCE_NAME", "Name of this server: folders, systemd unit and screen session."), txt: "INSTANCE_NAME" },
  nameKey("TARGET_DIR_NAME", "Folder under your home directory that holds every instance."),

  // ── BACKUPS ──
  {
    path: "BACKUPS.BACKUPS_PATH",
    type: "string",
    required: true,
    txt: "BACKUPS_PATH",
    valid: (value) => typeof value === "string" && (value === "none" || value.startsWith("/")),
    error:
      'BACKUPS.BACKUPS_PATH must be "none" (backups go into the install folder) or an absolute path that starts with / ' +
      '(for example "/mnt/backups"). Set it in variables.json.',
    description: 'Where backups go: "none" (inside the install folder) or an absolute path.',
  },
  {
    path: "BACKUPS.COMPRESSION_LEVEL",
    type: "integer",
    min: 1,
    max: 19,
    required: true,
    txt: "COMPRESSION_LEVEL",
    error: "BACKUPS.COMPRESSION_LEVEL must be a whole number between 1 and 19.",
    description: "zstd compression level; higher is smaller and slower.",
  },
  {
    path: "BACKUPS.MAX_STORAGE_GB",
    type: "integer",
    min: 1,
    required: true,
    txt: "MAX_STORAGE_GB",
    error: "BACKUPS.MAX_STORAGE_GB must be a positive whole number.",
    description: "Space all backups may take before the oldest are deleted.",
  },
  {
    path: "BACKUPS.DO_GENERATION_BACKUPS",
    type: "boolean",
    unchecked: true,
    txt: "DO_GENERATION_BACKUPS",
    description: "Keep daily, weekly and monthly backups besides the hourly ones.",
  },
  retention("HOURLY", "Hourly backups to keep."),
  retention("DAILY", "Daily backups to keep."),
  retention("WEEKLY", "Weekly backups to keep."),
  retention("MONTHLY", "Monthly backups to keep."),
  {
    path: "BACKUPS.MAX_UPDATE_BACKUPS",
    type: "integer",
    min: 1,
    txt: "MAX_UPDATE_BACKUPS",
    default: 5,
    migrate: false,
    error: "BACKUPS.MAX_UPDATE_BACKUPS must be a positive whole number when set.",
    description: "Backups taken before an update to keep.",
  },
  tuning("MAX_CUSTOM_BACKUPS", "integer", 0, "Count limit for general and custom archives; 0 means none.", { min: 0 }),
  tuning("BACKUP_HOURLY_LEVEL", "integer", "COMPRESSION_LEVEL", "zstd level for hourly backups.", { min: 1, max: 19 }),
  tuning("BACKUP_ARCHIVE_LEVEL", "integer", "higher of COMPRESSION_LEVEL and 15", "zstd level for daily, weekly and monthly archives.", { min: 1, max: 19 }),
  tuning("BACKUP_ZSTD_THREADS", "integer", "half the cores, 1 to 4", "Threads zstd may use; 0 means all cores.", { min: 0, max: 256 }),
  tuning("BACKUP_STAGING_MODE", "enum", "auto", "How files are staged before they are compressed.", {
    values: ["auto", "mirror", "reflink", "fresh"],
  }),
  tuning("BACKUP_FOLLOW_SYMLINKS", "boolean", true, "Follow symlinks that point outside the server folder."),
  tuning("BACKUP_EXTRA_EXCLUDES", "words", "empty", "Space-separated rsync patterns left out of backups."),
  tuning("BACKUP_SPACE_MARGIN_PCT", "integer", 5, "Free-space margin, in percent, checked before a backup.", { min: 0, max: 50 }),
  tuning("BACKUP_TIMEOUT_MINUTES", "integer", 120, "A backup running longer than this is stopped.", { min: 1 }),
  tuning("BACKUP_SKIP_ALERT_AFTER", "integer", 3, "Skipped backups in a row before a notification.", { min: 1 }),
  tuning("BACKUP_ARCHIVE_MAX_ATTEMPTS", "integer", 3, "Failed attempts per archive tier and day before giving up.", { min: 1 }),
  tuning("BACKUP_LOG_MAX_MB", "integer", 10, "Size at which backup.log is rotated.", { min: 1 }),
  tuning("RESTORE_KEEP_OLD", "boolean", true, "Keep the replaced server folder after a restore."),
  tuning("RESTORE_KEEP_OLD_DAYS", "integer", 7, "Days until cleanup deletes that kept folder.", { min: 0 }),
  tuning("RESTORE_CARRY_OVER", "words", "logs crash-reports ledger.sqlite", "Names copied from the live server into the restored one."),

  // ── SERVER_CONTROL ──
  {
    path: "SERVER_CONTROL.USE_RCON",
    type: "boolean",
    skip: "falsy",
    txt: "USE_RCON",
    default: false,
    property: "enable-rcon",
    description: "Send commands over RCON instead of the screen session.",
  },
  {
    path: "SERVER_CONTROL.RCON_HOST",
    type: "string",
    unchecked: true,
    txt: "RCON_HOST",
    default: "localhost",
    description: "Host the scripts reach RCON on.",
  },
  {
    path: "SERVER_CONTROL.RCON_PORT",
    type: "number",
    min: 1,
    max: 65535,
    txt: "RCON_PORT",
    default: 25575,
    property: "rcon.port",
    error: "SERVER_CONTROL.RCON_PORT must be a valid port number (1-65535).",
    description: "RCON port.",
  },
  {
    path: "SERVER_CONTROL.RCON_PASSWORD",
    type: "string",
    unchecked: true,
    txt: "RCON_PASSWORD",
    default: "",
    property: "rcon.password",
    exampleDiffers: true,
    description: "RCON password; set your own.",
  },

  // ── NOTIFICATIONS ──
  {
    path: "NOTIFICATIONS.WEBHOOK_URL",
    type: "string",
    skip: "falsy",
    txt: "WEBHOOK_URL",
    default: "",
    exampleDiffers: true,
    description: "Discord webhook for notifications; empty turns them off.",
  },
  {
    path: "NOTIFICATIONS.WEBHOOK_EVENTS",
    type: "list",
    values: WEBHOOK_EVENTS,
    skip: "falsy",
    txt: "WEBHOOK_EVENTS",
    default: [],
    exampleDiffers: true,
    error: "NOTIFICATIONS.WEBHOOK_EVENTS must be an array.",
    description: "Events that send a notification.",
  },

  // ── RESTART_SCHEDULE ──
  {
    path: "RESTART_SCHEDULE.ENABLED",
    type: "boolean",
    unchecked: true,
    txt: "RESTART_ENABLED",
    default: false,
    description: "Restart the server on a schedule.",
  },
  {
    path: "RESTART_SCHEDULE.INTERVAL_HOURS",
    type: "integer",
    txt: "RESTART_INTERVAL_HOURS",
    default: 12,
    // cron's "*/N" hour field restarts its count at midnight, so only a
    // divisor of 24 gives an even interval; a multiple of 24 is whole days.
    valid: (h) => Number.isInteger(h) && h >= 1 && (h <= 24 ? 24 % h === 0 : h % 24 === 0),
    error:
      "RESTART_SCHEDULE.INTERVAL_HOURS must be a whole number of hours that divides 24 (1, 2, 3, 4, 6, 8, 12, 24) or is a multiple of 24.",
    description: "Hours between restarts: a divisor or a multiple of 24.",
  },
  {
    path: "RESTART_SCHEDULE.SKIP_IF_EMPTY",
    type: "boolean",
    unchecked: true,
    txt: "RESTART_SKIP_IF_EMPTY",
    default: true,
    description: "Skip the warning when no players are online.",
  },
  {
    path: "RESTART_SCHEDULE.WARN_SECONDS",
    type: "number",
    min: 5,
    txt: "RESTART_WARN_SECONDS",
    default: 30,
    error: "RESTART_SCHEDULE.WARN_SECONDS must be at least 5.",
    description: "Seconds players are warned before a restart.",
  },

  // ── API_SERVER ──
  {
    path: "API_SERVER.ENABLED",
    type: "boolean",
    txt: "API_SERVER_ENABLED",
    default: false,
    description: "Set up the API wrapper that minecraft-bot talks to.",
  },
  {
    path: "API_SERVER.PORT",
    type: "number",
    min: 1,
    max: 65535,
    txt: "API_SERVER_PORT",
    default: 3000,
    exampleDiffers: true,
    error: "API_SERVER.PORT must be a valid port number (1–65535).",
    description: "Port the API wrapper listens on.",
  },
  {
    path: "API_SERVER.API_KEY",
    type: "string",
    txt: "API_SERVER_KEY",
    default: "",
    exampleDiffers: true,
    description: "Shared secret, at least 32 characters (openssl rand -hex 32).",
  },
  {
    path: "API_SERVER.SERVICE_USER",
    type: "string",
    skip: "empty",
    pattern: /^[a-z_][a-z0-9_-]{0,31}$/,
    error: "API_SERVER.SERVICE_USER must be a Linux user name (lowercase letters, digits, - and _).",
    description: "Run the API wrapper as its own Linux user (docs/service-user.md).",
  },

  // ── MIRROR ──
  {
    path: "MIRROR.ENABLED",
    type: "boolean",
    txt: "MIRROR_ENABLED",
    default: false,
    migrate: false,
    description: "Turn the creative mirror on (docs/mirror.md).",
  },
  mirror("ROLE", "enum", '"source" is the survival server, "target" the creative server.', {
    values: ["source", "target"],
    error: 'MIRROR.ROLE must be "source" (the survival server) or "target" (the creative server).',
    requiredIf: (section) => section.ENABLED,
    requiredError: 'MIRROR.ROLE is required when MIRROR.ENABLED is true ("source" or "target").',
  }),
  mirror("REMOTE", "string", "Target only: mcsync@address of the survival server.", {
    skip: "empty",
    pattern: /^mcsync@[A-Za-z0-9._:-]+$/,
    error: "MIRROR.REMOTE must look like mcsync@host (the survival server's read-only account).",
    requiredIf: (section) => section.ENABLED && section.ROLE === "target",
    requiredError: "MIRROR.REMOTE (mcsync@host of the survival server) is required for a target.",
  }),
  mirror("SSH_PORT", "integer", "Target only: SSH port of the survival server.", {
    min: 1,
    max: 65535,
    runtimeDefault: 22,
    error: "MIRROR.SSH_PORT must be a valid port number (1-65535).",
  }),
  mirror("SOURCE_MODE", "enum", '"live" pauses saving briefly; "stage" copies the backup staging mirror.', {
    values: ["live", "stage"],
    runtimeDefault: "live",
    error: 'MIRROR.SOURCE_MODE must be "live" or "stage".',
  }),
  mirror("EXPORT_AT", "string", "Source: time of the nightly export, HH:MM.", { ...clockTime("EXPORT_AT"), runtimeDefault: "04:40" }),
  mirror("PULL_AT", "string", "Target: time of the nightly pull, HH:MM.", { ...clockTime("PULL_AT"), runtimeDefault: "05:15" }),
  mirror("BWLIMIT_KIB", "integer", "Pull speed limit in KiB/s; 0 means none.", {
    ...wholeNumberFromZero("BWLIMIT_KIB"),
    runtimeDefault: 40000,
  }),
  mirror("PARITY", "enum", "What a difference in mods between the servers does.", {
    values: ["warn", "refuse", "off"],
    runtimeDefault: "warn",
    error: 'MIRROR.PARITY must be "warn", "refuse" or "off".',
  }),
  mirror("MIN_REGION_RATIO_PCT", "integer", "Refuse a snapshot with fewer region files than this share of the mirror.", {
    min: 0,
    max: 100,
    runtimeDefault: 50,
    error: "MIRROR.MIN_REGION_RATIO_PCT must be a whole number from 0 to 100.",
  }),
  mirror("MAX_SNAPSHOT_GB", "integer", "Refuse a larger snapshot; 0 means no limit.", {
    ...wholeNumberFromZero("MAX_SNAPSHOT_GB"),
    runtimeDefault: 0,
  }),
  mirror("KEEP_SNAPSHOTS", "integer", "Source: snapshots to keep, at least 2.", {
    min: 2,
    runtimeDefault: 2,
    error: "MIRROR.KEEP_SNAPSHOTS must be at least 2 so a pull in progress never loses its snapshot.",
  }),
  mirror("SYNC_MODS", "boolean", "Target: run the source's mods.", {
    runtimeDefault: "false; true for a target created by setup",
  }),
  mirror("EXPORT_MODS", "boolean", "Source: put its mods in the snapshots.", { runtimeDefault: true }),
  mirror("PERMISSIONS", "boolean", "Target: install LuckPerms so every player may use /gamemode.", { runtimeDefault: true }),
  mirror("DIMS", "list", "Dimensions to mirror.", {
    values: DIMENSIONS,
    valid: (dims) => Array.isArray(dims) && dims.length > 0 && dims.every((d) => DIMENSIONS.includes(d)),
    runtimeDefault: "minecraft/overworld",
    error: `MIRROR.DIMS must be a non-empty list of ${DIMENSIONS.join(", ")}.`,
  }),
  mirror("EXTRAS", "strings", "Extra world folders to mirror, for example modplayerdata.", {
    valid: (extras) =>
      Array.isArray(extras) &&
      extras.every((x) => typeof x === "string" && /^[A-Za-z0-9_.-]+$/.test(x) && !NOT_MIRROR_EXTRAS.test(x)),
    runtimeDefault: "none",
    error: "MIRROR.EXTRAS must be a list of plain world folder names that are not server state (for example modplayerdata).",
  }),

  // ── JAVA.SERVER ──
  serverKey("MAX_PLAYERS", "number", "Player limit.", {
    min: 1,
    property: "max-players",
    error: "JAVA.SERVER.MAX_PLAYERS must be a positive number.",
  }),
  serverKey("MOTD", "string", "Text shown in the server list.", { unchecked: true, property: "motd" }),
  serverKey("SEED", "string", "World seed; empty picks a random one.", { unchecked: true, property: "level-seed" }),
  serverKey("WHITELIST", "boolean", "Only listed players may join.", { unchecked: true, property: "white-list" }),
  serverKey("DIFFICULTY", "enum", "Game difficulty.", {
    values: ["peaceful", "easy", "normal", "hard"],
    property: "difficulty",
    error: "JAVA.SERVER.DIFFICULTY must be one of: peaceful, easy, normal, hard",
  }),
  serverKey("PVP", "boolean", "Players can hurt each other.", { unchecked: true, property: "pvp" }),
  serverKey("FLIGHT_ENABLED", "boolean", "Do not kick players for flying.", { unchecked: true, property: "allow-flight" }),
  serverKey("ALLOW_CRACKED", "boolean", "Accept clients without a Mojang account. Unsafe outside a private network.", {
    unchecked: true,
    property: "online-mode",
    propertyValue: (allow) => !allow,
  }),
  serverKey("PORT", "integer", "Port the Minecraft server listens on.", {
    required: false,
    min: 1,
    max: 65535,
    default: 25565,
    property: "server-port",
    error: "JAVA.SERVER.PORT must be a valid port number (1-65535).",
  }),
  vanillaKey("VERSION", "string", 'Minecraft version, or "latest".'),
  vanillaKey("SNAPSHOT", "boolean", '"latest" may pick a snapshot.'),
  vanillaKey("USE_FABRIC", "boolean", "Install the Fabric mod loader."),
  vanillaKey("MODS.PERFORMANCE_MODS", "boolean", "Fabric: install the performance mods."),
  vanillaKey("MODS.UTILITY_MODS", "boolean", "Fabric: install the utility mods."),
  vanillaKey("MODS.OPTIONAL_MODS", "boolean", "Fabric: install the optional mods."),
  vanillaKey("MODS.EXCLUDE", "strings", "Mod slugs left out of the install.", {
    unchecked: false,
    notInExample: true,
    error: "JAVA.SERVER.VANILLA.MODS.EXCLUDE must be an array of mod slugs.",
  }),

  // ── JAVA.JAVA_ARGS_CONFIG ──
  memory("minMemory", "-Xms", "Memory Java starts with."),
  memory("maxMemory", "-Xmx", "Most memory Java may use; keep it below the free memory of the computer."),
  memory("metaspaceLimit", "-XX:MaxMetaspaceSize=", "Limit for Java class metadata."),
  javaArg("garbageCollector", "enum", "Java garbage collector.", {
    required: true,
    values: ["g1gc", "zgc"],
    error: "JAVA.JAVA_ARGS_CONFIG.garbageCollector must be one of: g1gc, zgc",
  }),
  javaArg("enableStringDeduplication", "boolean", "Let Java merge identical strings to save memory.", {
    unchecked: true,
    jvm: "-XX:+UseStringDeduplication",
  }),
  gcKey("g1gc", "maxPauseMillis", "integer", "-XX:MaxGCPauseMillis=", "Target length of a G1 pause in milliseconds."),
  gcKey("g1gc", "g1NewSizePercent", "integer", "-XX:G1NewSizePercent=", "Smallest share of the heap for new objects.", { experimental: true }),
  gcKey("g1gc", "g1MaxNewSizePercent", "integer", "-XX:G1MaxNewSizePercent=", "Largest share of the heap for new objects.", { experimental: true }),
  gcKey("g1gc", "heapRegionSize", "string", "-XX:G1HeapRegionSize=", "G1 region size."),
  gcKey("g1gc", "reservePercent", "integer", "-XX:G1ReservePercent=", "Heap share kept free as a reserve."),
  gcKey("g1gc", "heapWastePercent", "integer", "-XX:G1HeapWastePercent=", "Garbage share G1 may leave uncollected."),
  gcKey("g1gc", "mixedGCCountTarget", "integer", "-XX:G1MixedGCCountTarget=", "Mixed collections G1 spreads old regions over."),
  gcKey("g1gc", "initiatingHeapOccupancyPercent", "integer", "-XX:InitiatingHeapOccupancyPercent=", "Heap use that starts a marking cycle."),
  gcKey("g1gc", "survivorRatio", "integer", "-XX:SurvivorRatio=", "Size of eden compared with a survivor space."),
  gcKey("g1gc", "parallelRefProcEnabled", "boolean", "-XX:+ParallelRefProcEnabled", "Process references with several threads."),
  gcKey("g1gc", "disableExplicitGC", "boolean", "-XX:+DisableExplicitGC", "Ignore collections that mods ask for."),
  gcKey("g1gc", "alwaysPreTouch", "boolean", "-XX:+AlwaysPreTouch", "Claim all heap memory at start."),
  gcKey("g1gc", "perfDisableSharedMem", "boolean", "-XX:+PerfDisableSharedMem", "Do not write Java performance data to disk."),
  gcKey("zgc", "uncommitDelay", "string", "-XX:ZUncommitDelay=", "How long memory stays unused before ZGC returns it."),
  gcKey("zgc", "uncommitDelayOnIdle", "string", "-XX:ZUncommitDelayOnIdle=", "The same delay while the server is idle."),
  gcKey("zgc", "heapReservePercent", "integer", "-XX:ZHeapReservePercent=", "Heap share ZGC keeps free."),
  gcKey("zgc", "concurrentGCThreads", "integer", "-XX:ConcGCThreads=", "Threads ZGC collects with while the server runs."),
  gcKey("zgc", "softMaxHeapSize", "string", "-XX:SoftMaxHeapSize=", "Heap size ZGC tries to stay under."),
  javaArg("miscFlags", "strings", "Further Java flags, added as written.", {
    valid: (flags) => !Array.isArray(flags) || flags.every((flag) => typeof flag === "string"),
    error: 'All items in "miscFlags" should be strings.',
  }),
];

const BY_PATH = new Map(KEYS.map((entry) => [entry.path, entry]));

/** The entry for a path; throws on a misspelled one. */
function key(path) {
  const entry = BY_PATH.get(path);
  if (!entry) throw new Error(`no such key in the schema: ${path}`);
  return entry;
}

/** The entries directly inside one object of variables.json. */
const keysIn = (section) => KEYS.filter((e) => e.path.slice(0, e.path.lastIndexOf(".")) === section);

/** The value at a dot path, undefined when any part of it is missing. */
const valueAt = (data, path) => path.split(".").reduce((node, part) => node?.[part], data);

/** One KEY="value" line per default that migrate.sh appends to an old variables.txt. */
const migrationLines = () =>
  KEYS.filter((e) => e.txt && e.default !== undefined && e.migrate !== false).map(
    (e) => `${e.txt}="${Array.isArray(e.default) ? e.default.join(" ") : e.default}"`,
  );

module.exports = { KEYS, WEBHOOK_EVENTS, key, keysIn, valueAt, migrationLines };

if (require.main === module) process.stdout.write(`${migrationLines().join("\n")}\n`);
