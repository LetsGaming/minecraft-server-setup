// The server type table: which recorded modLoader values the tools accept.
const test = require("node:test");
const assert = require("node:assert/strict");
const { SERVER_TYPES, serverType, installersFor, typeFromUseFabric } = require("../../src/scripts/update/lib/serverTypes.js");

test("recorded modLoader values map to a server type", () => {
  assert.equal(serverType(null), "vanilla");
  assert.equal(serverType("fabric"), "fabric");
  assert.equal(serverType("Fabric"), "fabric");
});

test("an unknown or missing modLoader fails", () => {
  assert.throws(() => serverType("forge"), /records modLoader "forge"/);
  assert.throws(() => serverType("toString"), /server types: vanilla, fabric/);
  assert.throws(() => serverType(undefined), /records no modLoader/);
});

test("every type needs an installer, and no other", () => {
  const all = { vanilla() {}, fabric() {} };
  assert.equal(installersFor(all), all);
  assert.throws(() => installersFor({ vanilla() {} }), /do not match/);
  assert.throws(() => installersFor({ ...all, quilt() {} }), /do not match/);
});

test("USE_FABRIC picks a type whose recorded value maps back to it", () => {
  for (const useFabric of [true, false]) {
    const type = typeFromUseFabric(useFabric);
    assert.equal(serverType(SERVER_TYPES[type].modLoader), type);
  }
});
