/**
 * The server types the suite installs. A new type gets a row here; every tool
 * that installs a server jar then refuses to run until it has an installer for it.
 *
 * modLoader: what downloaded_versions.json records for the type.
 */
const SERVER_TYPES = {
  vanilla: { modLoader: null },
  fabric: { modLoader: "fabric" },
};

/**
 * The SERVER_TYPES key for a recorded modLoader. The vanilla setup records null,
 * and a server pack records the loader as CurseForge spells it ("Fabric").
 */
function serverType(modLoader) {
  if (modLoader === null) return "vanilla";
  const type = String(modLoader).toLowerCase();
  if (modLoader !== undefined && Object.hasOwn(SERVER_TYPES, type)) return type;
  const found = modLoader === undefined ? "no modLoader" : `modLoader ${JSON.stringify(modLoader)}`;
  throw new Error(
    `downloaded_versions.json records ${found}, and this script can only update these server types: ${Object.keys(SERVER_TYPES).join(", ")}. ` +
      "Nothing was changed. If the server is one of them, set modLoader in downloaded_versions.json to it; otherwise update the server by hand.",
  );
}

/** A tool's installers by server type; throws unless they match the table. */
function installersFor(installers) {
  const wanted = Object.keys(SERVER_TYPES).sort().join(", ");
  const given = Object.keys(installers).sort().join(", ");
  if (wanted !== given) {
    throw new Error(`Installers for "${given}" do not match the server types "${wanted}".`);
  }
  return installers;
}

/** The SERVER_TYPES key for JAVA.SERVER.VANILLA.USE_FABRIC in variables.json. */
function typeFromUseFabric(useFabric) {
  return useFabric ? "fabric" : "vanilla";
}

module.exports = { SERVER_TYPES, serverType, installersFor, typeFromUseFabric };
