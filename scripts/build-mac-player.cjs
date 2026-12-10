const { execFileSync } = require("node:child_process");
const { chmodSync, copyFileSync, existsSync, mkdirSync, mkdtempSync, realpathSync, renameSync, rmSync, writeFileSync } = require("node:fs");
const path = require("node:path");

const root = path.join(__dirname, "..");
const vendor = path.join(root, "vendor");
const nodeHeaders = process.env.LANTERN_NODE_HEADERS ?? path.resolve(process.execPath, "../../include/node");
const capture = (command, args) => execFileSync(command, args, { encoding: "utf8" }).trim();

if (process.platform !== "darwin" || !existsSync(path.join(nodeHeaders, "node_api.h"))) {
  throw new Error("Use macOS and a Node.js distribution with N-API headers. Set LANTERN_NODE_HEADERS if needed.");
}

const prefix = capture("brew", ["--prefix", "mpv"]);
const brewPrefix = capture("brew", ["--prefix"]);
const library = path.join(prefix, "lib", "libmpv.2.dylib");
mkdirSync(vendor, { recursive: true });
const staged = mkdtempSync(path.join(vendor, "macos-"));
const dependencies = new Map();
const minimumVersions = [];

function macMinimum(binary) {
  return capture("xcrun", ["vtool", "-show-build", binary]).match(/\bminos (\d+(?:\.\d+)*)/)?.[1] ?? "14.0";
}

function collect(source, installedName = path.basename(source), executable = false) {
  const realSource = realpathSync(source);
  if (dependencies.has(installedName)) {
    if (dependencies.get(installedName) !== realSource) throw new Error("Conflicting Mac library names: " + installedName);
    return;
  }
  dependencies.set(installedName, realSource);
  minimumVersions.push(macMinimum(realSource));
  const target = path.join(staged, installedName);
  if (!executable) copyFileSync(realSource, target);
  chmodSync(target, 0o755);
  const id = executable ? null : capture("otool", ["-D", realSource]).split("\n")[1]?.trim();
  const loadPaths = capture("otool", ["-L", realSource]).split("\n").slice(1)
    .map((line) => line.trim().split(" (compatibility version ")[0]);
  for (const loadPath of loadPaths) {
    if (!loadPath || loadPath === id || loadPath.startsWith("/usr/lib/") || loadPath.startsWith("/System/")) continue;
    const name = path.basename(loadPath);
    const libDir = path.dirname(realSource);
    const expand = (value) => value.replace(/^@loader_path(?=\/|$)/, libDir);
    let sourcePath = expand(loadPath);
    if (loadPath.startsWith("@rpath/")) {
      const paths = Array.from(capture("otool", ["-l", realSource]).matchAll(
        /cmd LC_RPATH\s+cmdsize \d+\s+path (.+) \(offset \d+\)/g,
      ), (match) => expand(match[1]));
      sourcePath = [...paths, libDir, path.join(brewPrefix, "lib")]
        .map((directory) => path.join(directory, loadPath.slice("@rpath/".length))).find(existsSync);
    }
    if (!sourcePath || !path.isAbsolute(sourcePath)) throw new Error("Unresolved Mac library: " + loadPath);
    if (realpathSync(sourcePath) !== realSource) {
      collect(sourcePath, name);
      execFileSync("install_name_tool", ["-change", loadPath, "@loader_path/" + name, target]);
    }
  }
  if (!executable) execFileSync("install_name_tool", ["-id", "@loader_path/" + installedName, target]);
  execFileSync("codesign", ["--force", "--sign", "-", "--timestamp=none", target]);
}

try {
  const binary = path.join(staged, "video.node");
  execFileSync("clang++", [
    "-std=c++17", "-bundle", "-undefined", "dynamic_lookup", "-fobjc-arc", "-Wno-deprecated-declarations",
    "-mmacosx-version-min=" + macMinimum(library), "-I" + nodeHeaders, "-I" + path.join(prefix, "include"),
    "-framework", "AppKit", "-framework", "OpenGL", library,
    path.join(root, "desktop", "macos", "VideoSurface.mm"), "-o", binary,
  ], { stdio: "inherit" });
  collect(binary, "video.node", true);
  const leaves = Array.from(dependencies.entries()).filter(([name]) => name !== "video.node");
  const components = leaves.map(([file, filename]) => {
    const match = filename.match(/\/Cellar\/([^/]+)\/([^/]+)/);
    return { file, formula: match?.[1], version: match?.[2] };
  });
  const minimumSystemVersion = minimumVersions.sort((a, b) => b.localeCompare(a, "en", { numeric: true }))[0];
  writeFileSync(path.join(staged, "runtime-sources.json"), JSON.stringify({ minimumSystemVersion, components }, null, 2) + "\n");
  execFileSync("sips", ["-s", "format", "png", "-z", "512", "512", path.join(root, "assets", "lantern.ico"),
    "--out", path.join(staged, "app-icon.png")]);

  const output = path.join(vendor, "macos");
  rmSync(output, { recursive: true, force: true });
  renameSync(staged, output);
} catch (error) {
  rmSync(staged, { recursive: true, force: true });
  throw error;
}
