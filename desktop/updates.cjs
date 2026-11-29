function createWindowsUpdates(updater, { version, installed }) {
  let data = { version, phase: installed ? "idle" : "uninstalled" };
  function change(phase, extra = {}) { data = { version, phase, ...extra }; }
  const status = () => ({ ...data });
  if (!installed) return { status, act: status };
  updater.autoDownload = false;
  updater.autoInstallOnAppQuit = false;
  updater.allowPrerelease = false;
  updater.allowDowngrade = false;
  updater.disableWebInstaller = true;
  updater.logger = null;
  updater.on("update-available", (info) => change("available", { latest: info.version }));
  updater.on("update-not-available", () => change("current"));
  updater.on("download-progress", (progress) => {
    if (data.phase === "downloading" && Number.isFinite(progress.percent)) {
      change("downloading", { latest: data.latest, percent: Math.max(0, Math.min(100, Math.round(progress.percent))) });
    }
  });
  updater.on("update-downloaded", (info) => change("ready", { latest: info.version }));
  function failure(error) {
    if (data.phase === "no-release" || data.phase === "error") return;
    const message = String(error?.message ?? "");
    change(data.phase === "checking" && (/404|latest\.yml|no published (?:release|version)/i.test(message) ||
      error?.code === "ERR_UPDATER_CHANNEL_FILE_NOT_FOUND") ? "no-release" : "error");
  }
  updater.on("error", failure);

  function act() {
    if (data.phase === "checking" || data.phase === "downloading" || data.phase === "installing") return status();
    if (data.phase === "ready") {
      change("installing", { latest: data.latest });
      try { updater.quitAndInstall(true, true); } catch (error) { failure(error); }
    } else if (data.phase === "available") {
      change("downloading", { latest: data.latest, percent: 0 });
      void updater.downloadUpdate().catch(failure);
    } else {
      change("checking");
      void updater.checkForUpdates().then((result) => {
        if (!result && data.phase === "checking") change("no-release");
      }).catch(failure);
    }
    return status();
  }
  return { status, act };
}

module.exports = { createWindowsUpdates };
