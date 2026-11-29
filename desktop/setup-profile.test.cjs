const assert = require("node:assert/strict");
const { mkdtempSync, readFileSync, rmdirSync, unlinkSync, writeFileSync } = require("node:fs");
const { tmpdir } = require("node:os");
const path = require("node:path");
const test = require("node:test");
const { shouldOfferSetup } = require("./setup-profile.cjs");

function profileFixture(t) {
  const profile = mkdtempSync(path.join(tmpdir(), "lantern-setup-test-"));
  const prefs = path.join(profile, "Preferences");
  t.after(() => {
    unlinkSync(prefs);
    unlinkSync(path.join(profile, "lantern-setup-profile"));
    rmdirSync(profile);
  });
  return { profile, prefs };
}

test("a fresh profile can return to setup after Chromium creates preferences", (t) => {
  const { profile, prefs } = profileFixture(t);
  assert.equal(shouldOfferSetup(profile), true);
  writeFileSync(prefs, "{}");
  assert.equal(shouldOfferSetup(profile), true);
});

test("an existing Lantern profile skips automatic setup without any custom add-ons", (t) => {
  const { profile, prefs } = profileFixture(t);
  writeFileSync(prefs, "{}");
  assert.equal(shouldOfferSetup(profile), false);
  assert.equal(shouldOfferSetup(profile), false);
  assert.equal(readFileSync(prefs, "utf8"), "{}");
});
