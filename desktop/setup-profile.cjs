const { existsSync, readFileSync, writeFileSync } = require("node:fs");
const path = require("node:path");

function shouldOfferSetup(profile) {
  const marker = path.join(profile, "lantern-setup-profile");
  try {
    return readFileSync(marker, "utf8") === "new";
  } catch (error) {
    if (error.code !== "ENOENT") return false;
  }

  // Classify the profile before Chromium starts. An existing profile may have no custom add-ons.
  const fresh = !existsSync(path.join(profile, "Preferences")) &&
    !existsSync(path.join(profile, "Local Storage", "leveldb", "CURRENT"));
  try {
    writeFileSync(marker, fresh ? "new" : "existing", { flag: "wx" });
    return fresh;
  } catch (error) {
    return error.code === "EEXIST" ? shouldOfferSetup(profile) : fresh;
  }
}

module.exports = { shouldOfferSetup };
