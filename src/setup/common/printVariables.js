"use strict";

// Prints keys of variables.json for shell code, each value followed by a NUL
// byte, so that no value is ever parsed or evaluated by the shell. A missing or
// empty value prints as the schema's default, a list or object as JSON. The file
// is not validated; that is loadVariables.js.
//
// Usage: node printVariables.js <variables.json> <dot.path>...
// Exit: 0 printed, 1 unreadable file or unknown key.

const fs = require("fs");
const { key, valueAt } = require("./schema");

const [file, ...paths] = process.argv.slice(2);
const data = JSON.parse(fs.readFileSync(file, "utf8"));

const output = paths.map((path) => {
  let value = valueAt(data, path);
  if (value === undefined || value === null || value === "" || value === 0) value = key(path).default ?? "";
  const text = typeof value === "object" ? JSON.stringify(value) : String(value);
  return `${text.replaceAll("\0", "")}\0`;
});
process.stdout.write(output.join(""));
