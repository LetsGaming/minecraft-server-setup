"use strict";

// Status output in one format: "[LEVEL] text". Warnings and errors go to
// stderr. Writes through console, so JSON mode can silence it.

const { format } = require("util");

const COLORS = { OK: 32, WARN: 33, ERROR: 31 };

function colorEnabled(stream, env = process.env) {
  if (env.NO_COLOR) return false;
  if ((env.TERM || "dumb") === "dumb") return false;
  return env.MC_SETUP_FORCE_TTY === "1" || Boolean(stream.isTTY);
}

// Leading newlines stay in front of the tag.
function tagged(level, stream, args) {
  const text = format(...args);
  const lead = /^\n*/.exec(text)[0];
  const tag =
    COLORS[level] && colorEnabled(stream) ? `\x1b[${COLORS[level]}m[${level}]\x1b[0m` : `[${level}]`;
  return `${lead}${tag} ${text.slice(lead.length)}`;
}

const info = (...args) => console.log(tagged("INFO", process.stdout, args));
const ok = (...args) => console.log(tagged("OK", process.stdout, args));
const warn = (...args) => console.warn(tagged("WARN", process.stderr, args));
const error = (...args) => console.error(tagged("ERROR", process.stderr, args));

/** The text of an error() line without its tag, for JSON output. */
const untagged = (text) => text.replace(/^(\n*)(?:\x1b\[31m)?\[ERROR\](?:\x1b\[0m)? /, "$1");

// A warning that JSON mode must not silence: straight to stderr, not through console.
const warnAlways = (...args) => process.stderr.write(`${tagged("WARN", process.stderr, args)}\n`);

module.exports = { info, ok, warn, warnAlways, error, untagged, colorEnabled };
