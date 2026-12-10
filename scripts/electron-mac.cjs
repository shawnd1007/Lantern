const { files } = require("../package.json").build;
const { minimumSystemVersion } = require("../vendor/macos/runtime-sources.json");
const identity = process.env.LANTERN_MAC_SIGN_IDENTITY || "-";
const developerId = identity.startsWith("Developer ID Application:");

module.exports = {
  appId: "org.lanternplayer.macos",
  files,
  directories: { output: "release/macos" },
  extraMetadata: {
    version: "0.6.0-macos.2",
    description: "An open-source player for Stremio add-ons",
  },
  extraResources: [{ from: "vendor/macos", to: "macos", filter: ["*.dylib", "video.node", "runtime-sources.json"] }],
  mac: {
    identity,
    type: developerId ? "distribution" : "development",
    hardenedRuntime: developerId,
    notarize: developerId,
    icon: "vendor/macos/app-icon.png",
    minimumSystemVersion,
    artifactName: "Lantern-Player-${version}-macOS-${arch}.${ext}",
    target: ["dmg", "zip"],
  },
};
