// setup/common/schema.js against the files that must agree with it: the
// template, the generated reference and the defaults the shell scripts apply.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");

const ROOT = path.join(__dirname, "..", "..");
const { KEYS, valueAt, key } = require("../../src/setup/common/schema");
const { generate, TARGET } = require("../../src/setup/common/generateConfigDocs");

const read = (...parts) => fs.readFileSync(path.join(ROOT, ...parts), "utf8").replaceAll("\r\n", "\n");
const example = JSON.parse(read("variables.example.json"));

function leaves(node, prefix = "") {
  return Object.entries(node).flatMap(([name, value]) =>
    value && typeof value === "object" && !Array.isArray(value) ? leaves(value, `${prefix}${name}.`) : [`${prefix}${name}`],
  );
}

const TYPES = {
  boolean: (v) => typeof v === "boolean",
  integer: (v) => Number.isInteger(v),
  number: (v) => typeof v === "number",
  string: (v) => typeof v === "string",
  words: (v) => typeof v === "string",
  enum: (v) => typeof v === "string",
  list: (v) => Array.isArray(v),
  strings: (v) => Array.isArray(v),
};

test("every key has a type and a one-line description, and no name is used twice", () => {
  for (const entry of KEYS) {
    assert.ok(TYPES[entry.type], `${entry.path}: unknown type ${entry.type}`);
    assert.match(entry.description, /^[^\n]+$/, entry.path);
  }
  for (const field of ["path", "txt", "property", "jvm"]) {
    const names = KEYS.map((e) => e[field]).filter(Boolean);
    assert.deepEqual(names.filter((name, i) => names.indexOf(name) !== i), [], `${field} used twice`);
  }
});

test("variables.example.json has the schema's keys and no others", () => {
  const inExample = leaves(example);
  assert.deepEqual(inExample.filter((p) => !KEYS.some((e) => e.path === p)), [], "in the example, not in the schema");
  const expected = KEYS.filter((e) => !e.optional && !e.notInExample).map((e) => e.path);
  assert.deepEqual(expected.filter((p) => !inExample.includes(p)), [], "in the schema, not in the example");
});

test("variables.example.json has values of the right type, within limits and equal to the defaults", () => {
  for (const entry of KEYS) {
    const value = valueAt(example, entry.path);
    if (value === undefined) continue;
    assert.ok(TYPES[entry.type](value), `${entry.path} is not of type ${entry.type}`);
    if (entry.min !== undefined) assert.ok(value >= entry.min, `${entry.path} is below ${entry.min}`);
    if (entry.max !== undefined) assert.ok(value <= entry.max, `${entry.path} is above ${entry.max}`);
    if (entry.values) for (const item of [value].flat()) assert.ok(entry.values.includes(item), `${entry.path}: ${item}`);
    if (entry.default !== undefined && !entry.exampleDiffers) assert.deepEqual(value, entry.default, entry.path);
  }
});

test("docs/configuration.md is up to date (node src/setup/common/generateConfigDocs.js)", () => {
  assert.equal(fs.readFileSync(TARGET, "utf8").replaceAll("\r\n", "\n"), generate());
});

test("load_variables.sh applies the schema's defaults to an old variables.txt", () => {
  const script = read("src", "scripts", "common", "load_variables.sh");
  const fallbacks = [...script.matchAll(/^export (\w+)="\$\{\1:-([^}]*)\}"/gm)];
  assert.ok(fallbacks.length > 0);
  for (const [, name, value] of fallbacks) {
    const entry = KEYS.find((e) => e.txt === name);
    assert.ok(entry, `${name} is not in the schema`);
    assert.equal(value, [entry.default].flat().join(" "), name);
  }
});

test("the documented number defaults of the backup and mirror keys are the scripts' own", () => {
  const scripts = [
    ["src", "scripts", "backup", "lib", "bk_common.sh"],
    ["src", "scripts", "backup", "lib", "bk_space.sh"],
    ["src", "scripts", "backup", "automation", "cleanup_backups.sh"],
    ["src", "mirror", "lib", "common.sh"],
  ].map((parts) => read(...parts)).join("\n");
  let found = 0;
  for (const entry of KEYS.filter((e) => e.txt && typeof e.runtimeDefault === "number")) {
    const name = entry.txt;
    const pattern = new RegExp(`_bk_default_int ${name} (\\d+)|\\$\\{${name}:-(\\d+)\\}`, "g");
    for (const match of scripts.matchAll(pattern)) {
      assert.equal(Number(match[1] ?? match[2]), entry.runtimeDefault, name);
      found += 1;
    }
  }
  assert.ok(found > 10, "the patterns no longer match the scripts");
  assert.throws(() => key("NO.SUCH_KEY"), /no such key/);
});
