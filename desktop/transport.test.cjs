const assert = require("node:assert/strict");
const test = require("node:test");
const { appUrl, networkUrl } = require("./transport.cjs");
const { playbackInput } = require("./mpv.cjs");

test("the desktop bridge stays on the exact local app origin", () => {
  assert.ok(appUrl("lantern://app/#/addons"));
  for (const url of ["https://app/", "lantern://app.other/", "lantern://other@app/"]) {
    assert.equal(appUrl(url), false);
  }
});

test("add-on transport accepts HTTPS and loopback and rejects unsupported URL types", () => {
  assert.equal(networkUrl("https://addon.example/config/manifest.json", { addon: true }).protocol, "https:");
  assert.equal(networkUrl("http://127.0.0.1:1234/manifest.json", { addon: true }).hostname, "127.0.0.1");
  for (const url of ["file:///manifest.json", "https://user:secret@addon.example/", "http://addon.example/"]) {
    assert.throws(() => networkUrl(url, { addon: true }));
  }
});

test("only supported stream request hints reach mpv", () => {
  const input = { url: "https://video.example/watch?sig=test", start: 13, title: "Demo",
    headers: { Referer: "https://video.example/", Cookie: "secret",
      Authorization: "secret", Origin: "invalid\r\nInjected: value", "User-Agent": "TestAgent" } };
  assert.deepEqual(playbackInput(input), {
    url: input.url, start: 13, title: "Demo",
    headers: ["Referer: https://video.example/", "User-Agent: TestAgent"]
  });
  assert.deepEqual(playbackInput({ ...input, url: "http://video.example/watch" }).headers, []);
  assert.throws(() => playbackInput({ url: "file:///secret" }));
});
