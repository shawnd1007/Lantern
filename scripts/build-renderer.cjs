const path = require("node:path");
const fs = require("node:fs");
const { spawnSync } = require("node:child_process");

const webapp = path.join(__dirname, "..", "webapp");
for (const name of ["typescript", "vite"]) {
  const manifest = path.join(webapp, "node_modules", name, "package.json");
  if (!fs.existsSync(manifest)) {
    console.error("Install the renderer dependencies with corepack npm ci in webapp first.");
    process.exit(1);
  }
  const { bin } = require(manifest);
  const executable = typeof bin === "string" ? bin : bin[name === "typescript" ? "tsc" : "vite"];
  const args = name === "vite" ? ["build", ...process.argv.slice(2)] : [];
  const compiled = spawnSync(process.execPath, [path.join(path.dirname(manifest), executable), ...args], {
    cwd: webapp, stdio: "inherit"
  });
  if (compiled.status !== 0) process.exit(compiled.status ?? 1);
}
