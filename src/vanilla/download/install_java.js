const { execSync, execFileSync } = require("child_process");
const output = require("../../scripts/update/lib/out");
const { jabbaInstallCommand } = require("../../scripts/update/lib/jabba");
const { JAVA } = require("../../../variables.json");
const {
  getJavaVersionFor,
  getVersionInfo,
} = require("../../setup/download/download_utils.js");

const fs = require("fs");
const path = require("path");
const loadVariables = require("../../setup/common/loadVariables");

const { TARGET_DIR_NAME, INSTANCE_NAME } = loadVariables();

function getLatestJabbaCandidate(javaVersion) {
  try {
    const listOutput = execSync(
      `bash -c '. ~/.jabba/jabba.sh && jabba ls-remote'`,
      { encoding: "utf8", timeout: 120_000 },
    );
    const versions = listOutput
      .split("\n")
      .map((line) => line.trim())
      .filter(
        (line) =>
          line.startsWith(`adopt@${javaVersion}.`) ||
          line.startsWith(`temurin@${javaVersion}.`),
      );
    if (versions.length === 0)
      throw new Error(`No Jabba candidates found for Java ${javaVersion}`);

    // Sort by the actual version after '@', newest first. A lexicographic
    // sort is wrong here: "17.0.9" sorts AFTER "17.0.10" as strings, so the
    // old `.sort().reverse()[0]` silently picked an older patch release.
    const semver = require("semver");
    const verOf = (candidate) => {
      const raw = candidate.split("@")[1] || "";
      return semver.coerce(raw) || semver.coerce("0.0.0");
    };
    versions.sort((a, b) => semver.rcompare(verOf(a), verOf(b)));
    return versions[0];
  } catch (err) {
    output.error(`Failed to fetch remote Jabba versions: ${err.message}`);
    process.exit(1);
  }
}

function installJava(candidate) {
  try {
    console.log(`Installing Java version: ${candidate}`);
    // The name is Jabba's remote data: checked, and passed as an argument.
    const [file, fileArgs] = jabbaInstallCommand(candidate);
    execFileSync(file, fileArgs, { stdio: "inherit", timeout: 20 * 60_000 });
    console.log(`Java ${candidate} installed and activated.`);
    setServerVariable(candidate);
  } catch (err) {
    output.error(`Java installation failed: ${err.message}`);
    process.exit(1);
  }
}

function setServerVariable(candidate) {
  const javaPath = `${process.env.HOME}/.jabba/jdk/${candidate}`;
  const javaBin = `${javaPath}/bin/java`;

  const MODPACK_DIR = path.join(
    process.env.MAIN_DIR,
    TARGET_DIR_NAME,
    "instances",
    INSTANCE_NAME,
  );
  const variablesTxtPath = path.join(MODPACK_DIR, "variables.txt");

  const javaVariableLine = `JAVA="${javaBin}"\n`;

  if (fs.existsSync(variablesTxtPath)) {
    // Replace existing JAVA= line or append
    let content = fs.readFileSync(variablesTxtPath, "utf-8");
    if (/^JAVA=.*$/m.test(content)) {
      content = content.replace(/^JAVA=.*$/m, `JAVA="${javaBin}"`);
      fs.writeFileSync(variablesTxtPath, content);
    } else {
      fs.appendFileSync(variablesTxtPath, javaVariableLine);
    }
  } else {
    fs.writeFileSync(variablesTxtPath, javaVariableLine);
  }

  console.log(`JAVA variable set to: ${javaBin}`);
}

// Entry point — now async to support dynamic Java version lookup
(async () => {
  let mcVersion = JAVA.SERVER.VANILLA.VERSION;
  if (!mcVersion) {
    output.error(
      "Minecraft version not specified in JAVA.SERVER.VANILLA.VERSION",
    );
    process.exit(1);
  }

  try {
    // Resolve "latest" to an actual version first
    if (mcVersion === "latest") {
      const { versionId } = await getVersionInfo(
        "latest",
        JAVA.SERVER.VANILLA.SNAPSHOT,
      );
      mcVersion = versionId;
      console.log(`Resolved "latest" to version ${mcVersion}`);
    }

    const javaVersion = await getJavaVersionFor(mcVersion);
    console.log(`Minecraft ${mcVersion} requires Java ${javaVersion}`);
    const jabbaCandidate = getLatestJabbaCandidate(javaVersion);
    installJava(jabbaCandidate);
  } catch (err) {
    output.error(err.message);
    process.exit(1);
  }
})();
