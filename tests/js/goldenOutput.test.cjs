// The files setup and migrate.sh write from a variables.json, byte for byte,
// against the copies in golden/. After a deliberate change to the output, for
// example a new key, regenerate them with UPDATE_GOLDEN=1 and review the diff.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");

const REPO = path.join(__dirname, "..", "..");
const GOLDEN = path.join(__dirname, "golden");
const UPDATE = process.env.UPDATE_GOLDEN === "1";
// The goldens hold Linux paths; setup only runs there.
const skip = process.platform === "win32" && "needs Linux paths and bash";

function compare(name, actual) {
  const file = path.join(GOLDEN, name);
  if (UPDATE) fs.writeFileSync(file, actual);
  assert.equal(actual, fs.readFileSync(file, "utf8"), name);
}

function writtenBy(configFile) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "golden-"));
  try {
    fs.cpSync(path.join(REPO, "src"), path.join(root, "src"), {
      recursive: true,
      filter: (source) => !source.includes("node_modules"),
    });
    fs.copyFileSync(configFile, path.join(root, "variables.json"));
    const config = JSON.parse(fs.readFileSync(configFile, "utf8"));
    const instance = path.join(root, "home", config.TARGET_DIR_NAME, "instances", config.INSTANCE_NAME);
    fs.mkdirSync(instance, { recursive: true });
    for (const script of ["set_common_variables", "set_server_variables", "set_server_properties"]) {
      const res = spawnSync(process.execPath, [path.join(root, "src", "setup", "variables", `${script}.js`)], {
        env: { ...process.env, MAIN_DIR: path.join(root, "home"), USER: "golden" },
        encoding: "utf8",
      });
      assert.equal(res.status, 0, res.stderr);
    }
    const read = (file) => fs.readFileSync(file, "utf8").replaceAll(root, "<ROOT>");
    return {
      "variables.txt": read(path.join(root, "src", "scripts", "common", "variables.txt")),
      "java-variables.txt": read(path.join(instance, "variables.txt")),
      "server.properties": read(path.join(instance, "server.properties")),
    };
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
}

for (const name of ["example", "full", "minimal", "falsy"]) {
  test(`setup writes the same files for the ${name} config`, { skip }, () => {
    const configFile =
      name === "example" ? path.join(REPO, "variables.example.json") : path.join(GOLDEN, name, "config.json");
    if (UPDATE) fs.mkdirSync(path.join(GOLDEN, name), { recursive: true });
    for (const [file, content] of Object.entries(writtenBy(configFile))) compare(path.join(name, file), content);
  });
}

test("migrate.sh appends the same lines to an empty variables.txt", { skip }, () => {
  const script = `set -euo pipefail
    MIGRATE_SCRIPT_DIR="$1"
    source "$1/migrate-lib/ui.sh"
    source "$1/migrate-lib/variables.sh"
    VARS_FILE=/dev/null
    plan_new_variables > /dev/null
    printf '%s\\n' "\${NEW_VARS[@]}"`;
  const res = spawnSync("bash", ["-c", script, "bash", REPO], { encoding: "utf8" });
  assert.equal(res.status, 0, res.stderr);
  compare("migrate-defaults.txt", res.stdout);
});
