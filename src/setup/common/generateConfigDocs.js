"use strict";

// Writes docs/configuration.md from schema.js and variables.example.json.
// Run it after changing either: node src/setup/common/generateConfigDocs.js

const fs = require("fs");
const path = require("path");
const { KEYS, valueAt } = require("./schema");

const ROOT = path.join(__dirname, "..", "..", "..");
const TARGET = path.join(ROOT, "docs", "configuration.md");

const code = (value) => `\`${value}\``;
const cell = (text) => String(text).replaceAll("|", "\\|");

function allowed(entry) {
  if (entry.values) return `${entry.type}: ${entry.values.map(code).join(", ")}`;
  if (entry.min !== undefined) {
    return entry.max === undefined ? `${entry.type}, at least ${entry.min}` : `${entry.type}, ${entry.min} to ${entry.max}`;
  }
  return entry.type === "strings" || entry.type === "list" ? "list of strings" : entry.type;
}

function fallback(entry) {
  if (entry.default !== undefined) return code(JSON.stringify(entry.default));
  if (entry.runtimeDefault !== undefined) return cell(entry.runtimeDefault);
  if (entry.required) return "required";
  return "";
}

/** The value in the template, unless it is a placeholder or the key is not there. */
function example(entry, template) {
  const value = valueAt(template, entry.path);
  return value === undefined ? "" : code(cell(JSON.stringify(value)));
}

function generate() {
  const template = JSON.parse(fs.readFileSync(path.join(ROOT, "variables.example.json"), "utf8"));
  const sections = new Map();
  for (const entry of KEYS) {
    const cut = entry.path.lastIndexOf(".");
    const section = cut === -1 ? "" : entry.path.slice(0, cut);
    if (!sections.has(section)) sections.set(section, []);
    sections.get(section).push(entry);
  }

  const lines = [
    "# Configuration reference",
    "",
    "<!-- Generated from src/setup/common/schema.js. Do not edit; run: node src/setup/common/generateConfigDocs.js -->",
    "",
    "Every key of `variables.json`. **Default** is what applies when the key is left out; **required** keys must be there.",
    "**Example** is the value in `variables.example.json`. A change reaches an installed server only through setup or by editing its `variables.txt`.",
  ];
  for (const [section, entries] of sections) {
    lines.push("", `## ${section || "Top level"}`, "");
    lines.push("| Key | Type and allowed values | Default | Example | `variables.txt` | What it does |");
    lines.push("|---|---|---|---|---|---|");
    for (const entry of entries) {
      const name = entry.path.slice(entry.path.lastIndexOf(".") + 1);
      const txt = entry.txt ? code(entry.txt) : "";
      lines.push(`| ${code(name)} | ${allowed(entry)} | ${fallback(entry)} | ${example(entry, template)} | ${txt} | ${cell(entry.description)} |`);
    }
  }
  return `${lines.join("\n")}\n`;
}

module.exports = { generate, TARGET };

if (require.main === module) fs.writeFileSync(TARGET, generate());
