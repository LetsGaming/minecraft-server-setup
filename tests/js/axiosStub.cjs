// Preloaded with `node --require` so scripts under test get a canned axios.
// AXIOS_STUB_FILE points at a JSON map: url -> { status, json } or
// { status, bodyBase64, headers }. Every request is appended to
// AXIOS_STUB_LOG (one URL per line). No network is ever touched.
// { stall: true } stands for a connection that never answers: with a timeout the
// request fails the way axios reports one, without it the stub says so.
const Module = require("module");
const fs = require("fs");
const { Readable } = require("stream");

const realLoad = Module._load;

function table() {
  return JSON.parse(fs.readFileSync(process.env.AXIOS_STUB_FILE, "utf8"));
}

function stalled(url, config) {
  if (!(config?.timeout > 0)) {
    return new Error(`axios stub: ${url} stalled and the request has no timeout, so it would hang`);
  }
  return Object.assign(new Error(`timeout of ${config.timeout}ms exceeded`), { code: "ECONNABORTED" });
}

function lookup(url, config) {
  const entry = table()[url];
  if (process.env.AXIOS_STUB_LOG) fs.appendFileSync(process.env.AXIOS_STUB_LOG, url + "\n");
  if (!entry) {
    const err = new Error(`axios stub: no canned response for ${url}`);
    err.response = { status: 404, data: { description: "no canned response" } };
    throw err;
  }
  if (entry.stall) throw stalled(url, config);
  if (entry.status && entry.status >= 400) {
    const err = new Error(`Request failed with status code ${entry.status}`);
    err.response = { status: entry.status, data: entry.json ?? {} };
    throw err;
  }
  return entry;
}

function respond(entry, config) {
  if (config && config.responseType === "stream") {
    const body = Buffer.from(entry.bodyBase64 ?? "", "base64");
    return { status: 200, headers: entry.headers ?? {}, data: Readable.from([body]) };
  }
  return { status: entry.status ?? 200, headers: entry.headers ?? {}, data: entry.json };
}

function axios(config) {
  return Promise.resolve().then(() => respond(lookup(config.url, config), config));
}
// Like the real module, so scripts can set a default timeout on it.
axios.defaults = { timeout: 0 };
axios.get = (url, config) => Promise.resolve().then(() => respond(lookup(url, config), config));
// Webhook posts are only recorded (as "POST <url>"), never answered.
axios.post = (url) => {
  if (process.env.AXIOS_STUB_LOG) fs.appendFileSync(process.env.AXIOS_STUB_LOG, `POST ${url}
`);
  return Promise.resolve({ status: 204, data: {} });
};

Module._load = function (request, ...rest) {
  if (request === "axios") return axios;
  return realLoad.call(this, request, ...rest);
};
