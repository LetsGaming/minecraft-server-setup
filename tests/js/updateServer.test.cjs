const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { makeInstance, b64, sha } = require("./helpers.cjs");

function withInstance(fn) {
  return async () => {
    const inst = makeInstance();
    try {
      await fn(inst);
    } finally {
      inst.cleanup();
    }
  };
}

const MOJANG = "https://piston-meta.mojang.com/mc/game/version_manifest_v2.json";
const META = "https://meta.example/1.21.5.json";
const JAR_URL = "https://dl.example/server.jar";
const PROJECT = (slug) => `https://api.modrinth.com/v2/project/${slug}`;
const VERSIONS = (id) => `https://api.modrinth.com/v2/project/${id}/version`;

function seed(inst, { mods = {}, jarBody = "JAR", jarSha = "JAR" } = {}) {
  inst.writeManifest({ gameVersion: "1.21.1", modLoader: "vanilla", mods });
  inst.stub({
    [MOJANG]: {
      json: {
        latest: { release: "1.21.5", snapshot: "1.21.5" },
        versions: [{ id: "1.21.5", url: META }],
      },
    },
    [META]: {
      json: {
        javaVersion: { majorVersion: 21 },
        downloads: { server: { url: JAR_URL, sha1: sha("sha1", jarSha) } },
      },
    },
    [JAR_URL]: { bodyBase64: b64(jarBody), headers: {} },
    [PROJECT("sodium")]: { json: { id: "sod" } },
    [VERSIONS("sod")]: { json: [] },
  });
}

function withJava(inst, major) {
  const home = path.join(inst.root, "home");
  fs.mkdirSync(path.join(home, ".jabba", "jdk", `adopt@${major}.0.1`), { recursive: true });
  return { HOME: home, USERPROFILE: home };
}

const lines = (stdout) => stdout.trim().split("\n").filter(Boolean).map((l) => JSON.parse(l));

test(
  "--plan reports the target, the Java it needs and each mod's verdict, and changes nothing",
  withInstance((inst) => {
    seed(inst, { mods: { sodium: { versionId: "v1" } } });
    const env = withJava(inst, 17);
    const res = inst.run("update-server.js", ["1.21.5", "--plan", "--json"], env);
    assert.equal(res.code, 0, res.stderr);
    const [out] = lines(res.stdout);
    assert.equal(out.ok, true);
    assert.equal(out.current, "1.21.1");
    assert.equal(out.target, "1.21.5");
    assert.deepEqual(out.java, { required: "21", installed: false });
    assert.deepEqual(out.unavailable, ["sodium"]);
    assert.equal(inst.readManifest().gameVersion, "1.21.1", "the manifest is untouched");
    assert.equal(fs.existsSync(path.join(inst.server, "server.jar")), false, "no jar is written");
  }),
);

test(
  "--plan counts sit! as available when Modrinth has a build, so an upgrade keeps it",
  withInstance((inst) => {
    seed(inst, { mods: { "sit!": { versionId: "s1" } } });
    const table = JSON.parse(fs.readFileSync(inst.stubFile, "utf8"));
    table[PROJECT("sit!")] = { json: { id: "sitid" } };
    table[VERSIONS("sitid")] = {
      json: [{
        id: "s2",
        name: "Sit!",
        date_published: "2026-10-01T00:00:00Z",
        game_versions: ["1.21.5"],
        loaders: ["vanilla"],
        files: [{ primary: true, url: "https://cdn/sit.jar", hashes: { sha512: "ab" } }],
      }],
    };
    inst.stub(table);
    const res = inst.run("update-server.js", ["1.21.5", "--plan", "--json"], withJava(inst, 21));
    assert.equal(res.code, 0, res.stderr);
    const [out] = lines(res.stdout);
    assert.equal(out.ok, true);
    assert.deepEqual(out.unavailable, []);
  }),
);

test(
  "--plan sees an installed Java",
  withInstance((inst) => {
    seed(inst);
    const env = withJava(inst, 21);
    const res = inst.run("update-server.js", ["1.21.5", "--plan", "--json"], env);
    assert.deepEqual(lines(res.stdout)[0].java, { required: "21", installed: true });
  }),
);

test(
  "--apply swaps the jar first and records the version only afterwards",
  withInstance((inst) => {
    seed(inst);
    const env = withJava(inst, 21);
    const res = inst.run("update-server.js", ["1.21.5", "--apply", "--json"], env);
    assert.equal(res.code, 0, res.stderr);
    const events = lines(res.stdout);
    assert.deepEqual(events.map((e) => e.phase ?? "done"), ["java", "jar", "mods", "done"]);
    assert.equal(events.at(-1).ok, true);
    assert.equal(fs.readFileSync(path.join(inst.server, "server.jar"), "utf8"), "JAR");
    assert.equal(inst.readManifest().gameVersion, "1.21.5");
  }),
);

test(
  "a failed jar download leaves the recorded version alone",
  withInstance((inst) => {
    seed(inst, { jarBody: "TAMPERED", jarSha: "JAR" });
    const env = withJava(inst, 21);
    const res = inst.run("update-server.js", ["1.21.5", "--apply", "--json"], env);
    assert.equal(res.code, 1);
    const last = lines(res.stdout).at(-1);
    assert.equal(last.ok, false);
    assert.equal(inst.readManifest().gameVersion, "1.21.1", "the version is not recorded before the swap succeeds");
  }),
);

test(
  "--plan and --apply together are refused",
  withInstance((inst) => {
    seed(inst);
    const res = inst.run("update-server.js", ["--plan", "--apply", "--json"], withJava(inst, 21));
    assert.equal(res.code, 2);
    assert.equal(lines(res.stdout)[0].ok, false);
  }),
);

test("unavailableMods picks the statuses that mean no build", () => {
  const { unavailableMods } = require("../../src/scripts/update/update-server.js");
  const picked = unavailableMods({
    results: [
      { slug: "a", status: "up_to_date" },
      { slug: "b", status: "no_matching_version" },
      { slug: "c", status: "error" },
      { slug: "d", status: "update_available" },
    ],
  });
  assert.deepEqual(picked.map((m) => m.slug), ["b"], "a failed check is not a missing build");
});

const HOOK = "https://hooks.example/x";
const AXIOS_STUB = path.join(__dirname, "axiosStub.cjs").split(path.sep).join("/");

/** Environment for a run: a short check retry delay, and webhook bodies written to a file. */
function withHookLog(inst) {
  const log = path.join(inst.root, "hooks.log");
  const preload = path.join(inst.root, "hooks.cjs");
  fs.writeFileSync(
    preload,
    `require("axios").post = (url, body) => { require("fs").appendFileSync(${JSON.stringify(log)}, JSON.stringify(body) + "\\n"); return Promise.resolve({}); };\n`,
  );
  return {
    log,
    env: {
      NODE_OPTIONS: `--require ${AXIOS_STUB} --require ${preload.split(path.sep).join("/")}`,
      MC_TEST_RETRY_DELAY_MS: "1",
    },
  };
}

function failTheCheck(inst, slug) {
  const table = JSON.parse(fs.readFileSync(inst.stubFile, "utf8"));
  table[PROJECT(slug)] = { status: 503, json: {} };
  inst.stub(table);
}

test(
  "--plan lists a mod whose check failed as unchecked, not as unavailable",
  withInstance((inst) => {
    seed(inst, { mods: { sodium: { versionId: "v1" } } });
    failTheCheck(inst, "sodium");
    const res = inst.run("update-server.js", ["1.21.5", "--plan", "--json"], { ...withJava(inst, 21), MC_TEST_RETRY_DELAY_MS: "1" });
    assert.equal(res.code, 0, res.stderr);
    const [out] = lines(res.stdout);
    assert.deepEqual(out.unavailable, []);
    assert.deepEqual(out.unchecked, ["sodium"]);
  }),
);

test(
  "--apply succeeds with a mod that could not be checked and says which it was",
  withInstance((inst) => {
    seed(inst, { mods: { sodium: { versionId: "v1" } } });
    failTheCheck(inst, "sodium");
    const res = inst.run("update-server.js", ["1.21.5", "--apply", "--json"], { ...withJava(inst, 21), MC_TEST_RETRY_DELAY_MS: "1" });
    assert.equal(res.code, 0, res.stdout + res.stderr);
    const last = lines(res.stdout).at(-1);
    assert.equal(last.ok, true);
    assert.deepEqual(last.modUpdateFailed, ["sodium"]);
    assert.deepEqual(last.modUpdateUnchecked, ["sodium"]);
  }),
);

test(
  "an interactive update with a mod left behind says so, on screen and in the webhook",
  { skip: process.platform === "win32" && "runs the backup script with bash" },
  withInstance((inst) => {
    seed(inst, { mods: { sodium: { versionId: "v1" } } });
    failTheCheck(inst, "sodium");
    fs.appendFileSync(path.join(inst.scripts, "common", "variables.txt"), `WEBHOOK_URL="${HOOK}"\n`);
    fs.mkdirSync(path.join(inst.scripts, "backup"), { recursive: true });
    fs.writeFileSync(path.join(inst.scripts, "backup", "backup.sh"), "exit 0\n");
    const hooks = withHookLog(inst);
    const res = inst.run("update-server.js", ["1.21.5", "--yes"], { ...withJava(inst, 21), ...hooks.env });
    assert.equal(res.code, 0, res.stdout + res.stderr);
    assert.match(res.stdout, /could not be checked[\s\S]*sodium/i);
    assert.doesNotMatch(res.stdout, /not available for this version|fully updated/);
    assert.match(res.stdout.trim().split("\n").at(-1), /1 mod\(s\) were not updated: sodium/);
    const sent = fs.readFileSync(hooks.log, "utf8");
    assert.match(sent, /1 mod\(s\) were not updated/);
    assert.doesNotMatch(sent, /successfully/);
  }),
);

test(
  "--apply and the interactive update wait for the operation lock, --plan does not",
  withInstance((inst) => {
    seed(inst);
    const locks = path.join(inst.root, "locks");
    const held = path.join(locks, "operation_inst.lock.d");
    fs.mkdirSync(held, { recursive: true });
    fs.writeFileSync(path.join(held, "pid"), `${process.pid}\n`);
    const env = {
      ...withJava(inst, 21),
      INSTANCE_LOCK_DIR: locks,
      MC_TEST_NO_FLOCK: "1",
      MC_TEST_LOCK_WAIT: "1",
      MC_OPERATION_LOCK_HELD: "",
    };
    const apply = inst.run("update-server.js", ["1.21.5", "--apply", "--json"], env);
    assert.equal(apply.code, 75, apply.stdout + apply.stderr);
    assert.equal(lines(apply.stdout)[0].code, "busy");
    const interactive = inst.run("update-server.js", ["1.21.5", "--yes"], env);
    assert.equal(interactive.code, 75, interactive.stdout + interactive.stderr);
    assert.equal(fs.existsSync(path.join(inst.server, "server.jar")), false);
    const plan = inst.run("update-server.js", ["1.21.5", "--plan", "--json"], env);
    assert.equal(plan.code, 0, plan.stdout + plan.stderr);
    const child = inst.run("update-server.js", ["1.21.5", "--apply", "--json"], { ...env, MC_OPERATION_LOCK_HELD: "1" });
    assert.equal(child.code, 0, "the holder's own run goes straight through: " + child.stderr);
  }),
);

// S-007: an upgrade that needs a newer Java points the server at it.
test("setServerJava rewrites JAVA= in the server's variables.txt, and only there", () => {
  const { setServerJava } = require("../../src/scripts/update/update-server.js");
  const dir = fs.mkdtempSync(path.join(require("node:os").tmpdir(), "java-"));
  try {
    const file = path.join(dir, "variables.txt");
    fs.writeFileSync(file, 'JAVA_ARGS="-Xmx4G"\nJAVA="/old/jdk17/bin/java"\nUSE_FABRIC="false"\n', { mode: 0o640 });
    assert.equal(setServerJava(dir, "/home/mc/.jabba/jdk/temurin@21.0.5/bin/java"), true);
    assert.equal(
      fs.readFileSync(file, "utf8"),
      'JAVA_ARGS="-Xmx4G"\nJAVA="/home/mc/.jabba/jdk/temurin@21.0.5/bin/java"\nUSE_FABRIC="false"\n',
    );
    assert.equal(fs.statSync(file).mode & 0o777, 0o640);
    assert.throws(() => setServerJava(dir, '/x"; rm -rf ~; "'), /unusual Java path/);
    fs.writeFileSync(file, 'USE_FABRIC="false"\n');
    assert.equal(setServerJava(dir, "/j/bin/java"), false, "no JAVA= line: not a vanilla start");
    assert.equal(setServerJava(path.join(dir, "missing"), "/j/bin/java"), false);
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test("JDK names sort by version, not as strings", () => {
  const { compareJdkNames } = require("../../src/scripts/update/update-server.js");
  assert.deepEqual(
    ["temurin@21.0.9", "temurin@21.0.10", "adopt@21.0.2"].sort(compareJdkNames),
    ["temurin@21.0.10", "temurin@21.0.9", "adopt@21.0.2"],
  );
});

test("sendWebhook sends every event when WEBHOOK_EVENTS is empty, and only the listed ones otherwise", withInstance((inst) => {
  const { spawnSync } = require("node:child_process");
  const script = path.join(inst.scripts, "update", "update-server.js");
  const send = (events) => {
    fs.writeFileSync(inst.stubLog, "");
    const code = `require(${JSON.stringify(script)}).sendWebhook({ WEBHOOK_URL: "https://hooks.example/x", WEBHOOK_EVENTS: ${JSON.stringify(events)}, INSTANCE_NAME: "inst" }, "update_complete", "done")`;
    const res = spawnSync(process.execPath, ["-e", code], {
      encoding: "utf8",
      env: { ...process.env, NODE_OPTIONS: "--require " + path.join(__dirname, "axiosStub.cjs").split(path.sep).join("/"), AXIOS_STUB_FILE: inst.stubFile, AXIOS_STUB_LOG: inst.stubLog },
    });
    assert.equal(res.status, 0, res.stderr);
    return inst.requests();
  };
  assert.deepEqual(send(""), ["POST https://hooks.example/x"], "empty list means every event");
  assert.deepEqual(send("backup_failed"), [], "an unlisted event is not sent");
  assert.deepEqual(send("backup_failed update_complete"), ["POST https://hooks.example/x"]);
}));

for (const modLoader of ["forge", "NeoForge", undefined]) {
  for (const mode of ["--plan", "--apply"]) {
    test(
      `${mode} refuses a server type it cannot install (${modLoader ?? "none recorded"}) and changes nothing`,
      withInstance((inst) => {
        seed(inst);
        inst.writeManifest({ gameVersion: "1.21.1", modLoader, mods: {} });
        const jar = path.join(inst.server, "server.jar");
        fs.writeFileSync(jar, "OLD");
        const res = inst.run("update-server.js", ["1.21.5", mode, "--json"], withJava(inst, 21));
        assert.equal(res.code, 1, res.stdout);
        const out = lines(res.stdout).at(-1);
        assert.equal(out.ok, false);
        assert.match(out.error, /modLoader/);
        assert.match(out.error, /vanilla, fabric/);
        assert.equal(fs.readFileSync(jar, "utf8"), "OLD");
        assert.equal(inst.readManifest().gameVersion, "1.21.1");
      }),
    );
  }
}

test(
  "--apply treats a null modLoader, as the vanilla setup records it, as vanilla",
  withInstance((inst) => {
    seed(inst);
    inst.writeManifest({ gameVersion: "1.21.1", modLoader: null, mods: {} });
    const res = inst.run("update-server.js", ["1.21.5", "--apply", "--json"], withJava(inst, 21));
    assert.equal(fs.readFileSync(path.join(inst.server, "server.jar"), "utf8"), "JAR", res.stdout);
    assert.equal(inst.readManifest().gameVersion, "1.21.5");
    assert.equal(inst.readManifest().modLoader, null);
  }),
);

test(
  "--apply installs Fabric when a server pack recorded it as \"Fabric\"",
  withInstance((inst) => {
    seed(inst);
    inst.writeManifest({ gameVersion: "1.21.1", modLoader: "Fabric", mods: {} });
    const res = inst.run("update-server.js", ["1.21.5", "--apply", "--json"], withJava(inst, 21));
    assert.equal(res.code, 1, "the Fabric installer is not stubbed");
    assert.match(lines(res.stdout).at(-1).error, /meta\.fabricmc\.net|fabric/i);
    assert.equal(fs.existsSync(path.join(inst.server, "server.jar")), false, "no vanilla jar is written");
  }),
);
