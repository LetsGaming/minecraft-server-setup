"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("fs");
const path = require("path");
const { spawnSync } = require("child_process");

const REPO = path.join(__dirname, "..", "..");
const LIB = path.join(REPO, "src", "scripts", "update", "lib");
const OUT = path.join(LIB, "out.js");

function run(code, env = {}) {
  return spawnSync(process.execPath, ["-e", `const out = require(${JSON.stringify(OUT)});${code}`], {
    encoding: "utf8",
    env: { ...process.env, NO_COLOR: "1", ...env },
  });
}

test("each level has its format and stream", () => {
  const r = run('out.info("a", 1); out.ok("b"); out.warn("c"); out.error("\\nd:", "e");');
  assert.equal(r.stdout, "[INFO] a 1\n[OK] b\n");
  assert.equal(r.stderr, "[WARN] c\n\n[ERROR] d: e\n");
});

test("colour only for a terminal, and not with NO_COLOR or a dumb terminal", () => {
  const { colorEnabled, untagged } = require(OUT);
  const tty = { isTTY: true };
  assert.equal(colorEnabled(tty, { TERM: "xterm" }), true);
  assert.equal(colorEnabled({}, { TERM: "xterm" }), false);
  assert.equal(colorEnabled(tty, { TERM: "xterm", NO_COLOR: "1" }), false);
  assert.equal(colorEnabled(tty, { TERM: "dumb" }), false);
  const coloured = run('out.error("x")', { NO_COLOR: "", TERM: "xterm", MC_SETUP_FORCE_TTY: "1" });
  assert.equal(coloured.stderr, "\x1b[31m[ERROR]\x1b[0m x\n");
  assert.equal(untagged(coloured.stderr.trimEnd()), "x");
});

test("JSON mode keeps the error text without the tag", () => {
  const r = run(`
    const { createJsonMode } = require(${JSON.stringify(path.join(LIB, "json-mode.js"))});
    const mode = createJsonMode(true, { captureErrors: true });
    out.error("broke");
    mode.emit({ error: mode.lastError() });
  `);
  assert.equal(r.stdout, '{"error":"broke"}\n');
});

test("no module builds a level prefix of its own", () => {
  // prepare_mods.js is installed with the mirror, which carries no update/lib.
  const allowed = new Set(["src/scripts/update/lib/out.js", "src/mirror/prepare_mods.js"]);
  const found = [];
  const walk = (dir) => {
    for (const e of fs.readdirSync(path.join(REPO, dir), { withFileTypes: true })) {
      const rel = `${dir}/${e.name}`;
      if (e.isDirectory()) {
        if (e.name !== "node_modules") walk(rel);
      } else if (rel.endsWith(".js") && !allowed.has(rel)) {
        const text = fs.readFileSync(path.join(REPO, rel), "utf8");
        if (/["'`](\\n)*(\[(INFO|WARN|ERROR|OK)\]|(Warning|WARNING|Error):)/.test(text)) found.push(rel);
      }
    }
  };
  walk("src");
  assert.deepEqual(found, []);
});
