const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { makeInstance } = require("./helpers.cjs");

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

const PROJECT = (slug) => `https://api.modrinth.com/v2/project/${slug}`;
const VERSIONS = (id) => `https://api.modrinth.com/v2/project/${id}/version`;

function seed(inst) {
  inst.writeManifest({
    gameVersion: "1.21.1",
    modLoader: "fabric",
    mods: { sodium: { versionId: "v1" }, lithium: { versionId: "l1" } },
  });
  const version = (id) => ({
    id,
    name: `Release ${id}`,
    date_published: "2026-01-01T00:00:00Z",
    game_versions: ["1.21.5"],
    loaders: ["fabric"],
    files: [{ primary: true, url: `https://cdn/${id}.jar`, hashes: { sha512: "ab" } }],
  });
  inst.stub({
    [PROJECT("sodium")]: { json: { id: "sod" } },
    [VERSIONS("sod")]: { json: [version("v2")] },
    [PROJECT("lithium")]: { json: { id: "lit" } },
    [VERSIONS("lit")]: { json: [version("l1")] },
  });
}

test(
  "a vanilla server, which records no mod loader and has no mods, has nothing to check",
  withInstance((inst) => {
    inst.writeManifest({ gameVersion: "1.21.1", modLoader: null });
    const res = inst.run("check-updates.js", ["1.21.5", "--json"]);
    assert.equal(res.code, 0, res.stderr);
    assert.deepEqual(JSON.parse(res.stdout).results, []);
  }),
);

test(
  "mods without a recorded mod loader are still an error",
  withInstance((inst) => {
    inst.writeManifest({ gameVersion: "1.21.1", modLoader: null, mods: { sodium: { versionId: "v1" } } });
    const res = inst.run("check-updates.js", ["1.21.5", "--json"]);
    assert.equal(res.code, 1);
    assert.match(res.stderr, /mod loader/);
  }),
);

test(
  "without --only every installed mod is checked",
  withInstance((inst) => {
    seed(inst);
    const res = inst.run("check-updates.js", ["1.21.5", "--json"]);
    const out = JSON.parse(res.stdout);
    assert.equal(out.mcVersion, "1.21.5");
    assert.deepEqual(out.results.map((r) => [r.slug, r.status]), [
      ["sodium", "update_available"],
      ["lithium", "up_to_date"],
    ]);
  }),
);

test(
  "--only checks a single slug and leaves the JSON shape unchanged",
  withInstance((inst) => {
    seed(inst);
    const res = inst.run("check-updates.js", ["--mcVersion=1.21.5", "--only=sodium", "--json"]);
    const out = JSON.parse(res.stdout);
    assert.deepEqual(Object.keys(out), ["mcVersion", "modLoader", "results"]);
    assert.equal(out.results.length, 1);
    assert.equal(out.results[0].slug, "sodium");
    assert.equal(out.results[0].latestVersionName, "Release v2");
    assert.ok(inst.requests().every((u) => u.endsWith("/sodium") || u.includes("/sod/")));
  }),
);

test(
  "--only with a slug that is not installed reports invalid_entry",
  withInstance((inst) => {
    seed(inst);
    const res = inst.run("check-updates.js", ["1.21.5", "--only=ghost", "--json"]);
    const out = JSON.parse(res.stdout);
    assert.equal(out.results.length, 1);
    assert.equal(out.results[0].status, "invalid_entry");
    assert.equal(inst.requests().length, 0);
  }),
);

test(
  "a slug with Modrinth's other characters (sit!) is looked up as is and reported available",
  withInstance((inst) => {
    inst.writeManifest({ gameVersion: "1.21.1", modLoader: "fabric", mods: { "sit!": { versionId: "s1" } } });
    inst.stub({
      [PROJECT("sit!")]: { json: { id: "sitid" } },
      [VERSIONS("sitid")]: {
        json: [{
          id: "s2",
          name: "Sit! 26.3",
          date_published: "2026-10-01T00:00:00Z",
          game_versions: ["26.3"],
          loaders: ["fabric"],
          files: [{ primary: true, url: "https://cdn/sit.jar", hashes: { sha512: "ab" } }],
        }],
      },
    });
    const res = inst.run("check-updates.js", ["--mcVersion=26.3", "--only=sit!", "--json"]);
    const out = JSON.parse(res.stdout);
    assert.deepEqual(out.results.map((r) => [r.slug, r.status, r.latestVersionId]), [["sit!", "update_available", "s2"]]);
    assert.ok(inst.requests().some((u) => u.endsWith("/project/sit!")), inst.requests().join("\n"));
  }),
);

/** Run a check in which every request to the sodium project fails `times` times first. */
function runFlaky(inst, { times, status, code }) {
  const preload = path.join(inst.root, "flaky.cjs");
  fs.writeFileSync(
    preload,
    `const axios = require("axios");
const real = axios.get;
let left = ${times};
axios.get = (url, config) => {
  if (!url.endsWith("/project/sodium") || left-- <= 0) return real(url, config);
  require("fs").appendFileSync(process.env.AXIOS_STUB_LOG, url + "\\n");
  const err = new Error("no answer");
  err.code = ${JSON.stringify(code ?? null)};
  if (${status ?? 0}) err.response = { status: ${status ?? 0}, data: {} };
  return Promise.reject(err);
};
`,
  );
  const res = inst.run("check-updates.js", ["1.21.5", "--only=sodium", "--json"], {
    NODE_OPTIONS: `--require ${path.join(__dirname, "axiosStub.cjs").split(path.sep).join("/")} --require ${preload.split(path.sep).join("/")}`,
    MC_TEST_RETRY_DELAY_MS: "1",
  });
  return {
    status: JSON.parse(res.stdout).results[0].status,
    tries: inst.requests().filter((u) => u.endsWith("/project/sodium")).length,
  };
}

for (const [name, failure] of [
  ["a timeout", { code: "ECONNABORTED" }],
  ["HTTP 429", { status: 429 }],
  ["HTTP 503", { status: 503 }],
]) {
  test(
    `a request that ends in ${name} is tried again`,
    withInstance((inst) => {
      seed(inst);
      assert.deepEqual(runFlaky(inst, { times: 3, ...failure }), { status: "update_available", tries: 4 });
    }),
  );
}

test(
  "after three retries the mod is reported as an error",
  withInstance((inst) => {
    seed(inst);
    assert.deepEqual(runFlaky(inst, { times: 99, status: 500 }), { status: "error", tries: 4 });
  }),
);

test(
  "an HTTP 404 is not tried again",
  withInstance((inst) => {
    seed(inst);
    assert.deepEqual(runFlaky(inst, { times: 99, status: 404 }), { status: "error", tries: 1 });
  }),
);
