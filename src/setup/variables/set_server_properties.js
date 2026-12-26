"use strict";

const path = require("path");
const fs = require("fs");
const loadVariables = require("../common/loadVariables");
const { applyProperties } = require("../common/properties");
const { keysIn, valueAt } = require("../common/schema");

const vars = loadVariables();
const { TARGET_DIR_NAME, INSTANCE_NAME } = vars;

// ── Security: warn loudly when offline mode (cracked clients) is enabled ──
if (vars.JAVA.SERVER.ALLOW_CRACKED) {
  const banner = [
    "",
    "╔══════════════════════════════════════════════════════════╗",
    "║  ⚠  SECURITY WARNING: ALLOW_CRACKED is enabled           ║",
    "║                                                           ║",
    "║  online-mode=false will be written to server.properties.  ║",
    "║  This disables Mojang authentication: ANY client can     ║",
    "║  connect using any username, including impersonating       ║",
    "║  existing players (bypasses whitelist by name).           ║",
    "║                                                           ║",
    "║  Only enable this on a private LAN with trusted players.  ║",
    "║  Set ALLOW_CRACKED: false in variables.json to disable.   ║",
    "╚══════════════════════════════════════════════════════════╝",
    "",
  ].join("\n");
  process.stderr.write(banner + "\n");
}

const MODPACK_DIR = path.join(
  process.env.MAIN_DIR,
  TARGET_DIR_NAME,
  "instances",
  INSTANCE_NAME,
);
const serverPropsPath = path.join(MODPACK_DIR, "server.properties");

function updateServerProperties() {
  if (!fs.existsSync(serverPropsPath)) {
    fs.writeFileSync(serverPropsPath, "", "utf-8");
  }

  let content = fs.readFileSync(serverPropsPath, "utf-8");

  const updates = {};
  for (const entry of keysIn("JAVA.SERVER").filter((e) => e.property)) {
    let value = valueAt(vars, entry.path);
    if (value === undefined) value = entry.default;
    updates[entry.property] = entry.propertyValue ? entry.propertyValue(value) : value;
  }

  // Add RCON settings if enabled
  const useRcon = valueAt(vars, "SERVER_CONTROL.USE_RCON");
  if (useRcon) {
    for (const entry of keysIn("SERVER_CONTROL").filter((e) => e.property)) {
      updates[entry.property] = valueAt(vars, entry.path) || entry.default;
    }
  }

  content = applyProperties(content, updates);

  fs.writeFileSync(serverPropsPath, content, "utf-8");

  const rconStatus = useRcon ? " (RCON enabled)" : "";
  console.log(`Updated server.properties${rconStatus}.`);
}

updateServerProperties();
