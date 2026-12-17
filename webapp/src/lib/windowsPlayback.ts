import { escapeHtml } from "./dom";
import { icon } from "./icons";
import { getSettings, SUB_MIN, SUB_MAX, updateSettings } from "./settings";
import type { MpvStatus } from "./desktop";
import type { SubtitleTrack } from "./types";

const FULLSCREEN_CONTROLS_IDLE_MS = 3000;
const SUBTITLE_DELAY_STEP = 0.25;
const MAX_SUBTITLE_DELAY = 600;
const languageNames = typeof Intl.DisplayNames === "function"
  ? new Intl.DisplayNames(["en"], { type: "language", fallback: "none" }) : undefined;

function subtitleLanguage(lang: string): Intl.Locale | undefined {
  try { return new Intl.Locale(lang.trim().replaceAll("_", "-")); } catch { return undefined; }
}

function subtitleLabel(track: { lang: string; title?: string; forced?: boolean; hearingImpaired?: boolean }, fallback?: string): string {
  const locale = subtitleLanguage(track.lang);
  const language = locale?.language && languageNames?.of(locale.baseName);
  const label = [language || (track.lang !== "und" ? track.lang.toUpperCase() : ""), track.title];
  if (track.forced && !/\bforced\b/i.test(track.title ?? "")) label.push("Forced");
  if (track.hearingImpaired && !/\b(?:sdh|hearing impaired|cc)\b/i.test(track.title ?? "")) label.push("SDH");
  return [...new Set(label.filter(Boolean))].join(" · ") || fallback || "Unknown language";
}

function subtitleGroup(label: string, tracks: [string, string][]): HTMLOptGroupElement {
  const group = document.createElement("optgroup");
  group.label = label;
  const seen = new Map<string, number>();
  for (const [value, name] of tracks) {
    const occurrence = (seen.get(name) ?? 0) + 1;
    seen.set(name, occurrence);
    group.append(new Option(occurrence === 1 ? name : `${name} (${occurrence})`, value));
  }
  return group;
}

function time(seconds: number): string {
  const whole = Math.max(0, Math.floor(seconds));
  const hours = Math.floor(whole / 3600);
  const minutes = Math.floor(whole / 60) % 60;
  const remainder = String(whole % 60).padStart(2, "0");
  return hours ? hours + ":" + String(minutes).padStart(2, "0") + ":" + remainder : minutes + ":" + remainder;
}

export class WindowsPlayback {
  private readonly host: HTMLElement;
  private readonly video: HTMLElement;
  private readonly timeline: HTMLInputElement;
  private readonly position: HTMLElement;
  private readonly duration: HTMLElement;
  private readonly volume: HTMLInputElement;
  private readonly audio: HTMLSelectElement;
  private readonly subtitles: HTMLSelectElement;
  private readonly subtitleFeedback: HTMLElement;
  private readonly delayButtons: HTMLButtonElement[];
  private readonly autoSync: HTMLButtonElement | null;
  private readonly delayReset: HTMLButtonElement;
  private readonly fullscreenButton: HTMLButtonElement;
  private readonly pauseButton: HTMLButtonElement;
  private readonly nextEpisodeButton: HTMLButtonElement | null;
  private readonly sleepTimer: HTMLSelectElement;
  private readonly subtitleSize: HTMLInputElement;
  private readonly sleepRemaining: HTMLElement;
  private readonly observer: ResizeObserver;
  private dpi: MediaQueryList | null = null;
  private trackList = "";
  private subtitleTracks: NonNullable<MpvStatus["tracks"]> = [];
  private subtitleOptions: SubtitleTrack[] = [];
  private subtitleVersion = 0;
  private changingSubtitle = false;
  private subtitleDelay = 0;
  private delayRequests = 0;
  private fullscreen = false;
  private dragging = false;
  private options?: HTMLButtonElement;
  private playing = false;
  private hideTimer: ReturnType<typeof setTimeout> | undefined;
  private pointer: MpvStatus["pointer"];

  constructor(host: HTMLElement, title: string, skip: number, hasNextEpisode: boolean) {
    this.host = host;
    host.classList.add("lantern-playback");
    host.innerHTML = markup(title, skip, hasNextEpisode);
    this.video = host.querySelector<HTMLElement>("[data-native-video]")!;
    this.timeline = host.querySelector<HTMLInputElement>("[data-native-position]")!;
    this.position = host.querySelector<HTMLElement>("[data-native-elapsed]")!;
    this.duration = host.querySelector<HTMLElement>("[data-native-duration]")!;
    this.volume = host.querySelector<HTMLInputElement>("[data-native-volume]")!;
    this.audio = host.querySelector<HTMLSelectElement>("[data-native-audio]")!;
    this.subtitles = host.querySelector<HTMLSelectElement>("[data-native-subtitles]")!;
    this.subtitleFeedback = host.querySelector<HTMLElement>("[data-native-subtitle-feedback]")!;
    this.delayButtons = Array.from(host.querySelectorAll<HTMLButtonElement>("[data-native-subtitle-delay]"));
    this.delayReset = host.querySelector<HTMLButtonElement>("[data-native-subtitle-delay=reset]")!;
    this.autoSync = host.querySelector<HTMLButtonElement>("[data-native-sync]");
    if (this.autoSync) {
      const button = this.autoSync;
      button.onclick = () => {
        const enable = button.getAttribute("aria-pressed") !== "true";
        void globalThis.lantern?.subtitleSync(enable).catch(() => false);
      };
    }
    for (const button of this.delayButtons) {
      button.onclick = event => {
        const action = button.dataset.nativeSubtitleDelay;
        const offset = action === "earlier" ? -SUBTITLE_DELAY_STEP : SUBTITLE_DELAY_STEP;
        void this.changeSubtitleDelay(action === "reset" ? 0 : this.subtitleDelay + offset * (event.shiftKey ? 20 : 1));
      };
    }
    this.fullscreenButton = host.querySelector<HTMLButtonElement>("[data-native-action=fullscreen]")!;
    if (["windows", "macos"].includes(globalThis.lantern?.platform ?? "")) {
      const panel = host.querySelector<HTMLElement>(".lantern-player-settings")!;
      const buttons = host.querySelector<HTMLElement>(".lantern-player-buttons")!;
      panel.hidden = true;
      panel.id = "playback-options";
      this.options = document.createElement("button");
      this.options.textContent = "Options";
      this.options.setAttribute("aria-controls", panel.id);
      this.options.setAttribute("aria-expanded", "false");
      this.options.onclick = () => {
        panel.hidden = !panel.hidden;
        this.options!.setAttribute("aria-expanded", String(!panel.hidden));
        this.revealControls();
      };
      buttons.append(panel.querySelector("[data-native-action=next-source]")!,
        panel.querySelector(".lantern-player-volume")!, this.options, this.fullscreenButton);
      const aspect = host.querySelector<HTMLSelectElement>("[data-native-aspect]")!;
      aspect.onchange = () => { void globalThis.lantern?.aspect(aspect.value); };
    }
    this.pauseButton = host.querySelector<HTMLButtonElement>("[data-native-action=pause]")!;
    this.nextEpisodeButton = host.querySelector<HTMLButtonElement>("[data-native-action=next-episode]");
    this.sleepTimer = host.querySelector<HTMLSelectElement>("[data-native-sleep]")!;
    this.subtitleSize = host.querySelector<HTMLInputElement>("[data-native-subtitle-size]")!;
    const sizeOutput = host.querySelector<HTMLOutputElement>("[data-native-subtitle-size-output]")!;
    const showScale = () => {
      const percent = Math.round(this.subtitleSize.valueAsNumber * 100) + "%";
      sizeOutput.value = percent;
      this.subtitleSize.setAttribute("aria-valuetext", percent);
    };
    this.subtitleSize.value = String(getSettings().subtitleScale);
    showScale();
    this.subtitleSize.oninput = () => {
      showScale();
      void globalThis.lantern?.subtitleScale(this.subtitleSize.valueAsNumber);
    };
    this.subtitleSize.onchange = () => updateSettings({ subtitleScale: this.subtitleSize.valueAsNumber });
    this.sleepRemaining = host.querySelector<HTMLElement>("[data-native-sleep-remaining]")!;
    const setSleep = () => {
      const value = this.sleepTimer.value;
      const option = value === "off" || value === "end" ? value : Number(value) as 15 | 30 | 60 | 90 | 120;
      const action = getSettings().sleepDisplaysOnTimer === true ? "sleep-displays" : "close";
      void globalThis.lantern?.sleep({ option, action });
    };
    this.sleepTimer.onchange = setSleep;
    this.timeline.onpointerdown = () => { this.dragging = true; };
    this.timeline.onpointerup = this.timeline.onpointercancel = () => { this.dragging = false; };
    this.timeline.oninput = () => { this.position.textContent = time(this.timeline.valueAsNumber); };
    this.timeline.onchange = () => {
      this.dragging = false;
      void globalThis.lantern?.seekTo(this.timeline.valueAsNumber);
    };
    this.volume.oninput = () => void globalThis.lantern?.volume(this.volume.valueAsNumber);
    this.audio.onchange = () => void globalThis.lantern?.track("audio", Number(this.audio.value));
    this.subtitles.onchange = () => {
      void this.selectSubtitle(this.subtitles.value);
    };
    this.observer = new ResizeObserver(this.layout);
    this.observer.observe(this.video);
    window.addEventListener("resize", this.layout);
    host.addEventListener("pointermove", this.revealControls);
    host.addEventListener("pointerdown", this.revealControls);
    window.addEventListener("keydown", this.revealControls, true);
    this.watchDpi();
  }

  private watchDpi = () => {
    this.dpi?.removeEventListener("change", this.watchDpi);
    this.dpi = window.matchMedia("(resolution: " + window.devicePixelRatio + "dppx)");
    this.dpi.addEventListener("change", this.watchDpi);
    void this.layout();
  };

  layout = () => {
    const { left, top, right, bottom } = this.video.getBoundingClientRect();
    return globalThis.lantern?.layoutVideo({ left, top, right, bottom, scale: window.devicePixelRatio }).catch(() => false);
  };

  dispose(): void {
    ++this.subtitleVersion;
    clearTimeout(this.hideTimer);
    this.host.classList.remove("lantern-controls-hidden");
    this.host.removeEventListener("pointermove", this.revealControls);
    this.host.removeEventListener("pointerdown", this.revealControls);
    window.removeEventListener("keydown", this.revealControls, true);
    this.observer.disconnect();
    window.removeEventListener("resize", this.layout);
    this.dpi?.removeEventListener("change", this.watchDpi);
  }

  toggleFullscreen(): void {
    if (this.playing) this.setFullscreen(!this.fullscreen);
  }

  leaveFullscreen(): boolean {
    if (this.options?.getAttribute("aria-expanded") === "true") {
      this.options.click();
      this.options.focus();
      return true;
    }
    if (!this.fullscreen) return false;
    this.setFullscreen(false);
    return true;
  }

  private setFullscreen(value: boolean): void {
    this.updateFullscreen(value);
    void globalThis.lantern?.fullscreen(value);
  }

  private updateFullscreen(value: boolean): void {
    this.fullscreen = value;
    this.pointer = undefined;
    this.fullscreenButton.setAttribute("aria-pressed", String(value));
    this.fullscreenButton.setAttribute("aria-label", value ? "Exit fullscreen" : "Fullscreen");
    this.fullscreenButton.title = value ? "Exit fullscreen (F)" : "Fullscreen (F)";
    this.revealControls();
  }

  private revealControls = () => {
    clearTimeout(this.hideTimer);
    this.host.classList.remove("lantern-controls-hidden");
    if (this.fullscreen && this.playing) this.hideTimer = setTimeout(this.hideControls, FULLSCREEN_CONTROLS_IDLE_MS);
  };

  private hideControls = () => {
    if (this.options?.getAttribute("aria-expanded") === "true" || this.dragging ||
        this.host.querySelector("button:focus-visible, input:focus-visible, select:focus-visible, input:active, select:open")) {
      this.hideTimer = setTimeout(this.hideControls, FULLSCREEN_CONTROLS_IDLE_MS);
      return;
    }
    this.host.classList.add("lantern-controls-hidden");
  };

  sync(status: MpvStatus): void {
    const wasPlaying = this.playing;
    this.playing = status.state === "playing";
    if (this.fullscreen !== (status.fullscreen === true)) this.updateFullscreen(status.fullscreen === true);
    else if (wasPlaying !== this.playing) this.revealControls();
    // The embedded mpv child can own mouse messages, so also sample the Windows cursor.
    const pointer = status.pointer;
    if (this.fullscreen && pointer && (pointer.x !== this.pointer?.x || pointer.y !== this.pointer?.y)) {
      this.revealControls();
    }
    this.pointer = pointer;
    this.pauseButton.disabled = this.fullscreenButton.disabled = this.volume.disabled = !this.playing;
    if (this.nextEpisodeButton) this.nextEpisodeButton.disabled = !this.playing;
    this.updatePause(status.paused === true);
    if (status.sleep) {
      this.sleepTimer.value = String(status.sleep.option);
      this.sleepRemaining.textContent = status.sleep.deadline
        ? time(Math.ceil((status.sleep.deadline - Date.now()) / 1000))
        : status.sleep.option === "end"
          ? status.sleep.action === "sleep-displays" ? "Displays sleep at end" : "Closes at end"
          : "";
    }
    this.sleepTimer.disabled = !this.playing && this.sleepTimer.value === "off";
    this.subtitleSize.disabled = !this.playing;

    const duration = (status.durationMs ?? 0) / 1000;
    const position = (status.positionMs ?? 0) / 1000;
    this.timeline.disabled = duration <= 0;
    if (duration > 0 && !this.dragging) {
      this.timeline.max = String(duration);
      this.timeline.value = String(Math.min(duration, position));
      this.timeline.setAttribute("aria-valuetext", time(position) + " of " + time(duration));
      this.position.textContent = time(position);
    }
    if (duration <= 0) {
      this.position.textContent = "0:00";
      this.timeline.value = "0";
    }
    this.duration.textContent = duration > 0 ? time(duration) : "—";
    if (this.volume !== document.activeElement && status.volume !== undefined) this.volume.value = String(status.volume);

    const tracks = status.tracks ?? [];
    if (!this.delayRequests) this.subtitleDelay = status.subtitleDelay ?? 0;
    if (this.autoSync) {
      const mode = status.subtitleSync;
      const enabled = mode === "measuring" || mode === "matched";
      this.autoSync.hidden = !mode || mode === "unavailable";
      this.autoSync.disabled = !this.playing;
      this.autoSync.setAttribute("aria-pressed", String(enabled));
      this.autoSync.textContent = mode === "measuring" ? "Matching dialogue…" : mode === "matched" ? "Auto synced" :
        mode === "failed" ? "Retry sync" : "Auto sync";
      this.autoSync.title = enabled ? "Match dialogue locally during playback. Click to turn off and reset." :
        "Match subtitle timing to the playing audio. Allow a minute of dialogue.";
    }
    const signature = JSON.stringify(tracks);
    if (signature !== this.trackList) {
      this.trackList = signature;
      const audio = tracks.filter((track) => track.type === "audio");
      const choices = audio.map((track) => new Option(track.title || track.lang || "Track " + track.id, String(track.id)));
      this.audio.replaceChildren(...(choices.length ? choices : [new Option("—", "")]));
      const selected = audio.find((track) => track.selected);
      if (selected) this.audio.value = String(selected.id);
      this.audio.disabled = !audio.length;
      this.subtitleTracks = tracks.filter((track) => track.type === "sub");
      if (!this.changingSubtitle) this.renderSubtitles();
    }
    this.updateSubtitleDelay();
    this.subtitles.disabled = !this.playing || this.changingSubtitle || this.subtitles.options.length <= 1;
  }

  setSubtitleOptions(tracks: SubtitleTrack[]): void {
    this.subtitleOptions = tracks;
    if (tracks.length) void globalThis.lantern?.subtitles(tracks).catch(() => {});
    if (!this.changingSubtitle) this.renderSubtitles();
  }

  private renderSubtitles(): void {
    const embedded: [string, string][] = this.subtitleTracks.filter((track) => track.subtitleOption === undefined)
      .map((track) => [String(track.id), subtitleLabel(track, "Track " + track.id)]);
    const fromSource: [string, string][] = [];
    const fromAddons: [string, string][] = [];
    this.subtitleOptions.forEach((track, index) => {
      const label = subtitleLabel({ ...track, title: track.label });
      const value = `external:${index}`;
      if (track.source === "stream") fromSource.push([value, label]);
      else fromAddons.push([value, track.provider ? `${label} · ${track.provider}` : label]);
    });
    this.subtitles.replaceChildren(new Option("Off", "no"));
    for (const [name, tracks] of [["In the video", embedded], ["From this source", fromSource], ["From subtitle add-ons", fromAddons]] as const) {
      if (tracks.length) this.subtitles.append(subtitleGroup(name, tracks));
    }
    const selected = this.subtitleTracks.find((track) => track.selected);
    this.subtitles.value = selected?.subtitleOption !== undefined ? `external:${selected.subtitleOption}` : String(selected?.id ?? "no");
    this.subtitles.disabled = !this.playing || this.subtitles.options.length <= 1;
  }

  private async selectSubtitle(value: string): Promise<void> {
    if (!this.playing || this.changingSubtitle) return;
    const version = this.subtitleVersion;
    const external = value.startsWith("external:");
    const index = Number(value.slice("external:".length));
    const track = external ? this.subtitleOptions[index] : undefined;
    this.changingSubtitle = this.subtitles.disabled = true;
    this.subtitleFeedback.textContent = track ? "Loading subtitles…" : "";
    let success = false;
    try {
      success = (await (track ? globalThis.lantern?.selectSubtitle({ ...track, index }) :
        globalThis.lantern?.track("sub", value === "no" ? "no" : Number(value)))) === true;
    } catch {
      // Keep the last available subtitle if the request fails.
    }
    if (version !== this.subtitleVersion) return;
    this.changingSubtitle = false;
    this.subtitleFeedback.textContent = success ? "" : "Could not load this subtitle. Try another track.";
    this.renderSubtitles();
    if (success) this.subtitles.value = value;
  }

  private async changeSubtitleDelay(value: number): Promise<void> {
    if (!this.playing) return;
    const version = this.subtitleVersion;
    this.subtitleDelay = Math.max(-MAX_SUBTITLE_DELAY, Math.min(MAX_SUBTITLE_DELAY, value));
    this.delayRequests++;
    this.updateSubtitleDelay();
    const ok = await globalThis.lantern?.subtitleDelay(this.subtitleDelay).catch(() => false);
    if (version !== this.subtitleVersion) return;
    this.delayRequests--;
    this.subtitleFeedback.textContent = ok ? "" : "Could not change subtitle timing.";
  }

  private updateSubtitleDelay(): void {
    const enabled = this.playing && this.subtitleTracks.some((track) => track.selected);
    for (const button of this.delayButtons) button.disabled = !enabled;
    this.delayReset.disabled ||= this.subtitleDelay === 0;
    this.delayReset.textContent = `${this.subtitleDelay > 0 ? "+" : ""}${this.subtitleDelay.toFixed(2)}s`;
  }

  showSource(index: number, total: number, opening: boolean): void {
    const source = this.video.parentElement?.querySelector<HTMLElement>("[data-native-source]");
    const next = this.video.parentElement?.querySelector<HTMLButtonElement>("[data-native-action=next-source]");
    if (source) {
      source.hidden = total <= 1;
      source.textContent = "Source " + index + " of " + total;
    }
    if (next) {
      next.hidden = total <= 1;
      next.disabled = opening || index >= total;
    }
    if (opening) {
      const aspect = this.host.querySelector<HTMLSelectElement>("[data-native-aspect]");
      if (aspect) aspect.value = "fit";
      ++this.subtitleVersion;
      this.subtitleOptions = [];
      this.changingSubtitle = false;
      this.delayRequests = 0;
      this.subtitleFeedback.textContent = "";
      this.sync({ state: "idle", fullscreen: this.fullscreen });
      this.renderSubtitles();
    }
  }

  updatePause(paused: boolean): void {
    const label = paused ? "Play" : "Pause";
    this.pauseButton.innerHTML = icon(paused ? "play" : "pause");
    this.pauseButton.setAttribute("aria-label", label);
    this.pauseButton.title = label + " (Space)";
  }
}

function markup(title: string, skip: number, hasNextEpisode: boolean): string {
  return `
  <header class="lantern-playback-header">
    <button class="lantern-playback-back" data-native-action="close">${icon("back")} Back</button>
    <span class="lantern-source-counter" data-native-source hidden></span>
    <h1>${escapeHtml(title)}</h1>
  </header>
  <div class="lantern-video" data-native-video aria-label="Video"></div>
  <section class="lantern-player-controls" aria-label="Playback controls">
    <p role="status" data-native-status></p>
    <p class="lantern-subtitle-feedback" role="status" data-native-subtitle-feedback></p>
    <div class="lantern-player-timeline">
      <span data-native-elapsed>0:00</span>
      <input type="range" min="0" max="1" step="0.1" value="0" data-native-position aria-label="Playback position" disabled>
      <span data-native-duration>—</span>
    </div>
    <div class="lantern-player-actions">
      <div class="lantern-player-buttons">
        <button data-native-action="back10" aria-label="Back ${skip} seconds" title="Back ${skip} seconds">${icon("rewind")}<small>${skip}</small></button>
        <button class="lantern-player-pause" data-native-action="pause" aria-label="Pause" disabled>${icon("pause")}</button>
        <button data-native-action="fwd10" aria-label="Forward ${skip} seconds" title="Forward ${skip} seconds">${icon("fast-forward")}<small>${skip}</small></button>
        ${hasNextEpisode ? '<button data-native-action="next-episode" title="Next episode (N)" aria-keyshortcuts="N" disabled>Next episode</button>' : ""}
      </div>
      <div class="lantern-player-settings">
        <button class="lantern-next-source" data-native-action="next-source" hidden>Next source</button>
        <label>Sleep timer
          <select data-native-sleep aria-label="Sleep timer" disabled>
            <option value="off">Off</option><option value="15">15 min</option><option value="30">30 min</option>
            <option value="60">1 hour</option><option value="90">90 min</option><option value="120">2 hours</option>
            <option value="end">End of video</option>
          </select>
        </label>
        <span class="lantern-source-counter lantern-sleep-remaining" data-native-sleep-remaining></span>
        <label class="lantern-player-volume">${icon("volume-2")}<input type="range" min="0" max="100" value="100" data-native-volume aria-label="Volume" disabled></label>
        ${["windows", "macos"].includes(globalThis.lantern?.platform ?? "") ? `<label>Picture
          <select data-native-aspect aria-label="Aspect ratio">
            <option value="fit">Fit</option><option value="zoom">Zoom</option><option value="stretch">Stretch</option>
            <option value="16:9">16:9</option><option value="4:3">4:3</option>
          </select></label>` : ""}
        <label>Audio <select data-native-audio aria-label="Audio track" disabled><option>—</option></select></label>
        <label>Subtitles <select data-native-subtitles aria-label="Subtitles" disabled><option>Off</option></select></label>
        <div class="lantern-subtitle-sync" role="group" aria-label="Subtitle sync">
          ${["windows", "macos"].includes(globalThis.lantern?.platform ?? "") ? '<button data-native-sync aria-pressed="false" hidden>Auto sync</button>' : ""}
          <span>Sync</span>
          <button data-native-subtitle-delay="earlier" aria-label="Show subtitles earlier" title="Show subtitles 0.25 seconds earlier. Shift-click for 5 seconds." disabled>−</button>
          <button data-native-subtitle-delay="reset" aria-label="Reset subtitle sync" title="Reset subtitle sync" disabled>0.00s</button>
          <button data-native-subtitle-delay="later" aria-label="Show subtitles later" title="Show subtitles 0.25 seconds later. Shift-click for 5 seconds." disabled>+</button>
        </div>
        <label class="lantern-subtitle-size">Subtitle size
          <input type="range" min="${SUB_MIN}" max="${SUB_MAX}" step="0.05" value="1" data-native-subtitle-size aria-label="Subtitle size" disabled>
          <output data-native-subtitle-size-output>100%</output>
        </label>
        <button data-native-action="fullscreen" aria-label="Fullscreen" aria-pressed="false" title="Fullscreen (F)" disabled>${icon("fullscreen")}</button>
      </div>
    </div>
  </section>`;
}
