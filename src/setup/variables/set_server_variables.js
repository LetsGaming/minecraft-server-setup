const path = require("path");
const fs = require("fs");
const loadVariables = require("../common/loadVariables");
const { key, keysIn } = require("../common/schema");

const {
  TARGET_DIR_NAME,
  INSTANCE_NAME,
  JAVA: { JAVA_ARGS_CONFIG },
} = loadVariables();

const MODPACK_DIR = path.join(
  process.env.MAIN_DIR,
  TARGET_DIR_NAME,
  "instances",
  INSTANCE_NAME,
);
const variablesTxtPath = path.join(MODPACK_DIR, "variables.txt");

function buildJavaArgs(config) {
  const flags = [];
  const flagFor = (entry, value) => {
    if (!value) return;
    flags.push(entry.type === "boolean" ? entry.jvm : `${entry.jvm}${value}`);
  };
  const setting = (name) => key(`JAVA.JAVA_ARGS_CONFIG.${name}`);

  // Memory settings
  for (const name of ["minMemory", "maxMemory", "metaspaceLimit"]) flagFor(setting(name), config[name]);

  const gcChoice = config.garbageCollector;
  if (!gcChoice || !setting("garbageCollector").values.includes(gcChoice)) {
    throw new Error(
      "Invalid or missing garbageCollector (must be 'g1gc' or 'zgc').",
    );
  }

  // GC Flags
  flags.push(gcChoice === "g1gc" ? "-XX:+UseG1GC" : "-XX:+UseZGC");
  if (gcChoice === "zgc") flags.push("-XX:+UnlockExperimentalVMOptions");
  const gcSettings = config[gcChoice] || {};
  const gcKeys = keysIn(`JAVA.JAVA_ARGS_CONFIG.${gcChoice}`);
  const nameOf = (entry) => entry.path.slice(entry.path.lastIndexOf(".") + 1);

  // Experimental options must be unlocked before they are named
  const experimental = gcKeys.filter((e) => e.experimental && gcSettings[nameOf(e)]);
  if (experimental.length > 0) flags.push("-XX:+UnlockExperimentalVMOptions");
  for (const entry of experimental) flagFor(entry, gcSettings[nameOf(entry)]);
  for (const entry of gcKeys.filter((e) => !e.experimental)) flagFor(entry, gcSettings[nameOf(entry)]);

  // String Deduplication flag
  flagFor(setting("enableStringDeduplication"), config.enableStringDeduplication);

  // Misc flags
  if (Array.isArray(config.miscFlags)) {
    flags.push(...config.miscFlags);
  }

  return flags.join(" ");
}

function updateJavaArgsInVariablesFile() {
  if (!JAVA_ARGS_CONFIG) {
    throw new Error("Missing JAVA_ARGS_CONFIG in variables.json");
  }

  // variables.txt is sourced by bash, so the value is escaped like every other
  // one setup writes: unescaped, a miscFlags entry with " $ ` or \ in it would be
  // shell code at source time. One line, always.
  const escaped = buildJavaArgs(JAVA_ARGS_CONFIG)
    .replace(/\\/g, "\\\\")
    .replace(/"/g, '\\"')
    .replace(/\$/g, "\\$")
    .replace(/`/g, "\\`")
    .replace(/\r?\n/g, " ");
  const javaArgsString = `"${escaped}"`;

  if (!fs.existsSync(variablesTxtPath)) {
    fs.writeFileSync(variablesTxtPath, `JAVA_ARGS=${javaArgsString}`, "utf-8");
  }

  let variablesContent = fs.readFileSync(variablesTxtPath, "utf-8");

  const regex = /^JAVA_ARGS=.*$/m;
  if (regex.test(variablesContent)) {
    // A function, so "$&" or "$1" in the value is not a replacement pattern.
    variablesContent = variablesContent.replace(regex, () => `JAVA_ARGS=${javaArgsString}`);
  } else {
    variablesContent += `\nJAVA_ARGS=${javaArgsString}`;
  }

  fs.writeFileSync(variablesTxtPath, variablesContent, "utf-8");
  console.log("JAVA_ARGS updated in variables.txt.");
}

updateJavaArgsInVariablesFile();
