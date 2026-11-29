const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");

const root = path.join(__dirname, "..");
const output = path.join(root, "vendor", "window-host");
const csc = path.join(process.env.WINDIR || "C:\\Windows", "Microsoft.NET", "Framework64", "v4.0.30319", "csc.exe");
if (!fs.existsSync(csc)) {
  console.error("Windows .NET Framework 4.x (64-bit) is required to build the video host.");
  process.exit(1);
}
fs.mkdirSync(output, { recursive: true });
const result = spawnSync(csc, [
  "/nologo", "/target:exe", "/platform:x64", "/optimize+", "/reference:System.Windows.Forms.dll",
  "/out:" + path.join(output, "LanternVideoHost.exe"), path.join(root, "desktop", "windows", "VideoSurface.cs")
], { cwd: root, stdio: "inherit", windowsHide: true });
process.exit(result.status ?? 1);
