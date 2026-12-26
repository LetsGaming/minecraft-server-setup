// download_server.js
const fs     = require("fs");
const output = require("../../scripts/update/lib/out");
const path   = require("path");
const { spawn } = require("child_process");
const {
  getVersionInfo,
  getJavaVersionFor,
  saveGameVersion,
  saveModLoader,
  apiGet,
} = require("../../setup/download/download_utils.js");
const { JAVA } = require("../../../variables.json");
const {
  downloadVerified,
  downloadMavenVerified,
} = require("../../scripts/update/lib/download");
const {
  SERVER_TYPES,
  installersFor,
  typeFromUseFabric,
} = require("../../scripts/update/lib/serverTypes");

const outputDir = path.resolve(__dirname, "..", "temp");
if (!fs.existsSync(outputDir)) fs.mkdirSync(outputDir, { recursive: true });


async function installMinecraftServer() {
  const config = JAVA.SERVER.VANILLA;
  const version = config.VERSION;
  const snapshot = config.SNAPSHOT;
  const type = typeFromUseFabric(config.USE_FABRIC);

  try {
    const { versionId, metadataUrl } = await getVersionInfo(version, snapshot);
    await INSTALLERS[type]({ versionId, metadataUrl });
  } catch (err) {
    output.error("Server installation failed:", err.message);
    process.exit(1);
  }
}

async function installVanillaServer(versionId, metadataUrl) {
  console.log(`Downloading vanilla server for ${versionId}...`);
  const meta        = await apiGet(metadataUrl);
  const serverInfo  = meta.data.downloads?.server;
  const serverUrl   = serverInfo?.url;
  const expectedSha = serverInfo?.sha1;

  if (!serverUrl) throw new Error(`No vanilla server jar for ${versionId}`);

  const jarPath = path.join(outputDir, "server.jar");
  // Verified against Mojang's manifest SHA-1, and refused without one (S-021):
  // the upgrade path already failed closed here, setup skipped the check.
  if (!expectedSha) {
    throw new Error(`Mojang published no SHA-1 for the ${versionId} server jar; refusing it unverified.`);
  }
  await downloadVerified(serverUrl, jarPath, { sha1: expectedSha });

  console.log(`Vanilla server jar saved to ${jarPath}`);
  saveInformation(versionId, SERVER_TYPES.vanilla.modLoader);
}

function saveInformation(versionId, modLoader) {
  saveGameVersion(versionId);
  saveModLoader(modLoader);
  console.log(`Game version ${versionId} and mod loader ${modLoader} saved.`);
}

async function installFabricServer(versionId) {
  console.log(`Installing Fabric server for ${versionId}...`);

  const installerInfo = await apiGet(
    "https://meta.fabricmc.net/v2/versions/installer"
  );
  const stableInstaller = installerInfo.data.find((i) => i.stable);
  if (!stableInstaller) throw new Error("No stable Fabric installer found");

  const installerVersion = stableInstaller.version;
  const installerJar = `fabric-installer-${installerVersion}.jar`;
  const installerPath = path.join(outputDir, installerJar);
  const url = `https://maven.fabricmc.net/net/fabricmc/fabric-installer/${installerVersion}/${installerJar}`;

  // Verified against the checksum Fabric's maven publishes (S-021): this jar
  // is executed next.
  await downloadMavenVerified(url, installerPath);

  // Get the Java version for the Minecraft version (async API lookup)
  const javaVersion = await getJavaVersionFor(versionId);

  // Find the corresponding Java binary from Jabba
  const jabbaDir = path.join(process.env.HOME, ".jabba", "jdk");
  const installed = fs
    .readdirSync(jabbaDir)
    .find((name) => name.includes(`@${javaVersion}.`));
  if (!installed) {
    throw new Error(
      `No installed Jabba candidate found for Java ${javaVersion}`
    );
  }

  const javaBin = path.join(jabbaDir, installed, "bin", "java");
  if (!fs.existsSync(javaBin)) {
    throw new Error(`Java binary not found at ${javaBin}`);
  }

  await new Promise((resolve, reject) => {
    const java = spawn(
      javaBin,
      [
        "-jar",
        installerPath,
        "server",
        "-mcversion",
        versionId,
        "-downloadMinecraft",
      ],
      { cwd: outputDir, stdio: "inherit" }
    );

    java.on("exit", (code) => {
      fs.unlinkSync(installerPath);
      if (code === 0) {
        console.log("Fabric server installed successfully.");
        resolve();
      } else {
        reject(new Error(`Fabric installer failed (exit ${code})`));
      }
    });
  });
}

async function installMods(versionId) {
  const { PERFORMANCE_MODS, UTILITY_MODS, OPTIONAL_MODS, EXCLUDE } =
    JAVA.SERVER.VANILLA.MODS;
  const exclude = Array.isArray(EXCLUDE) ? EXCLUDE : [];
  const modsDir = path.join(outputDir, "mods");
  if (!fs.existsSync(modsDir)) fs.mkdirSync(modsDir, { recursive: true });

  const categories = [
    { flag: PERFORMANCE_MODS, name: "performance" },
    { flag: UTILITY_MODS, name: "utility" },
    { flag: OPTIONAL_MODS, name: "optional" },
  ];

  for (const { flag, name } of categories) {
    if (!flag) {
      console.log(`Skipping ${name} mods.`);
      continue;
    }

    const modFile = path.join(__dirname, `${name}_mods.txt`);
    if (!fs.existsSync(modFile)) {
      output.warn(`Missing ${modFile}, skipping.`);
      continue;
    }

    console.log(`Installing ${name} mods...`);
    await spawnModDownloader(modFile, modsDir, versionId, exclude);
  }
}


async function spawnModDownloader(modsFilePath, modsDir, versionId, exclude = []) {
  const modDownloader = path.resolve(
    __dirname,
    "..",
    "..",
    "setup",
    "download",
    "download_mods.js"
  );

  await new Promise((resolve, reject) => {
    const child = spawn(
      "node",
      [
        modDownloader,
        `--modSlugsFile=${modsFilePath}`,
        `--downloadDir=${modsDir}`,
        `--mcVersion=${versionId}`,
        `--modLoader=fabric`,
        ...(exclude.length ? ["--exclude", exclude.join(",")] : []),
      ],
      { stdio: "inherit" }
    );

    child.on("exit", (code) => {
      if (code === 0) resolve();
      else reject(new Error(`Mod downloader failed with exit ${code}`));
    });
  });
}

const INSTALLERS = installersFor({
  vanilla: ({ versionId, metadataUrl }) => installVanillaServer(versionId, metadataUrl),
  fabric: async ({ versionId }) => {
    saveInformation(versionId, SERVER_TYPES.fabric.modLoader);
    await installFabricServer(versionId);
    await installMods(versionId);
  },
});

installMinecraftServer();
