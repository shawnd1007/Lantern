import { streamSummary } from "./streamSummary";
import { escapeHtml } from "./dom";
import { icon } from "./icons";
import { getSettings, SUB_MIN, SUB_MAX, updateSettings } from "./settings";
import type { MpvStatus } from "./desktop";
import { TvPlaybackOptions } from "./tvPlaybackOptions";
import { TvPlaybackTimeline } from "./tvPlaybackTimeline";
import { subtitleLanguage } from "./subtitleLanguages";
import type { AndroidAspectRatio } from "./lantern";

const FULLSCREEN_CONTROLS_IDLE_MS = 3000;
const TV_CONTROLS_IDLE_MS = 5000;
const ASPECT_PREF = "lantern.android.aspect-ratio";
const ASPECT_OPTIONS: ReadonlyArray<readonly [AndroidAspectRatio, string]> = [
  ["fit", "Fit"], ["zoom", "Zoom"], ["stretch", "Stretch"], ["16:9", "16:9"], ["4:3", "4:3"],
];

function wireAspectRatio(field: HTMLSelectElement, remember: boolean): void {
  const apply = globalThis.lantern?.aspectRatio;
  if (!apply) return;
  let saved: string | null = null;
  if (remember) {
    try { saved = localStorage.getItem(ASPECT_PREF); } catch { /* Playback still works without storage. */ }
  }
  field.value = ASPECT_OPTIONS.find(([ratio]) => ratio === saved)?.[0] ?? "fit";
  function select(persist: boolean): void {
    const ratio = ASPECT_OPTIONS.find(([id]) => id === field.value)?.[0];
    if (!ratio) return;
    if (persist) {
      try { localStorage.setItem(ASPECT_PREF, ratio); } catch { /* Use this choice for the current playback. */ }
    }
    void apply!(ratio).catch(() => undefined);
  }
  field.onchange = () => select(remember);
  select(false);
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
  private readonly timeline: HTMLInputElement | null;
  private readonly position: HTMLElement;
  private readonly duration: HTMLElement;
  private readonly volume: HTMLInputElement;
  private readonly audio: HTMLSelectElement;
  private readonly subtitles: HTMLSelectElement;
  private readonly fullscreenButton: HTMLButtonElement | null;
  private readonly pauseButton: HTMLButtonElement;
  private readonly sleepTimer: HTMLSelectElement;
  private readonly subtitleSize: HTMLInputElement;
  private readonly sleepRemaining: HTMLElement;
  private readonly observer: ResizeObserver;
  private readonly tv = document.documentElement.classList.contains("lantern-android-tv");
  private readonly tvOptions: TvPlaybackOptions | null;
  private readonly tvTimeline: TvPlaybackTimeline | null;
  private dpi: MediaQueryList | null = null;
  private trackList = "";
  private fullscreen = false;
  private dragging = false;
  private playing = false;
  private hideTimer: ReturnType<typeof setTimeout> | undefined;
  private pointer: MpvStatus["pointer"];

  constructor(host: HTMLElement, title: string, skip: number) {
    this.host = host;
    host.classList.add("lantern-playback");
    if (this.tv) host.classList.add("lantern-controls-hidden");
    host.innerHTML = markup(title, skip, this.tv);
    this.video = host.querySelector<HTMLElement>("[data-native-video]")!;
    this.timeline = host.querySelector<HTMLInputElement>("[data-native-position]");
    this.position = host.querySelector<HTMLElement>("[data-native-elapsed]")!;
    this.duration = host.querySelector<HTMLElement>("[data-native-duration]")!;
    this.volume = host.querySelector<HTMLInputElement>("[data-native-volume]")!;
    this.audio = host.querySelector<HTMLSelectElement>("[data-native-audio]")!;
    this.subtitles = host.querySelector<HTMLSelectElement>("[data-native-subtitles]")!;
    this.fullscreenButton = host.querySelector<HTMLButtonElement>("[data-native-action=fullscreen]");
    const options = host.querySelector<HTMLButtonElement>("[data-phone-options]");
    if (options) {
      const panel = host.querySelector<HTMLElement>(".lantern-player-settings")!;
      panel.hidden = true;
      options.onclick = () => {
        panel.hidden = !panel.hidden;
        options.setAttribute("aria-expanded", String(!panel.hidden));
        if (panel.hidden) this.scheduleHide();
      };
      if (this.fullscreenButton) options.after(this.fullscreenButton);
    }
    this.pauseButton = host.querySelector<HTMLButtonElement>("[data-native-action=pause]")!;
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
      void globalThis.lantern?.sleep({ option });
    };
    this.sleepTimer.onchange = setSleep;
    const timeline = this.timeline;
    if (timeline) {
      timeline.onpointerdown = () => { this.dragging = true; };
      timeline.onpointerup = timeline.onpointercancel = () => { this.dragging = false; };
      timeline.oninput = () => { this.position.textContent = time(timeline.valueAsNumber); };
      timeline.onchange = () => {
        this.dragging = false;
        void globalThis.lantern?.seekTo(timeline.valueAsNumber);
      };
    }
    const tvSlider = host.querySelector<HTMLElement>("[data-tv-playback-position]");
    this.tvTimeline = tvSlider ? new TvPlaybackTimeline(tvSlider, this.position, time) : null;
    this.volume.oninput = () => void globalThis.lantern?.volume(this.volume.valueAsNumber);
    this.audio.onchange = () => void globalThis.lantern?.track("audio", Number(this.audio.value));
    this.subtitles.onchange = () => void globalThis.lantern?.track("sub",
      this.subtitles.value === "no" ? "no" : Number(this.subtitles.value));
    const aspect = host.querySelector<HTMLSelectElement>("[data-native-aspect]");
    if (aspect) wireAspectRatio(aspect, !this.tv);
    this.tvOptions = this.tv ? new TvPlaybackOptions(host) : null;
    this.observer = new ResizeObserver(this.layout);
    this.observer.observe(this.video);
    window.addEventListener("resize", this.layout);
    if (!this.tv) host.addEventListener("pointermove", this.revealControls);
    host.addEventListener("pointerdown", this.showControlsForRemote);
    window.addEventListener("keydown", this.revealFromKey, true);
    this.watchDpi();
  }

  private watchDpi = () => {
    this.unwatchDpi();
    this.dpi = window.matchMedia("(resolution: " + window.devicePixelRatio + "dppx)");
    if (this.dpi.addEventListener) this.dpi.addEventListener("change", this.watchDpi);
    else this.dpi.addListener(this.watchDpi);
    void this.layout();
  };

  private unwatchDpi(): void {
    if (this.dpi?.removeEventListener) this.dpi.removeEventListener("change", this.watchDpi);
    else this.dpi?.removeListener(this.watchDpi);
  }

  layout = () => {
    const { left, top, right, bottom } = this.video.getBoundingClientRect();
    return globalThis.lantern?.layoutVideo({ left, top, right, bottom, scale: window.devicePixelRatio }).catch(() => false);
  };

  dispose(): void {
    clearTimeout(this.hideTimer);
    this.tvOptions?.dispose();
    this.host.classList.remove("lantern-controls-hidden");
    this.host.removeEventListener("pointermove", this.revealControls);
    this.host.removeEventListener("pointerdown", this.showControlsForRemote);
    window.removeEventListener("keydown", this.revealFromKey, true);
    this.observer.disconnect();
    window.removeEventListener("resize", this.layout);
    this.unwatchDpi();
  }

  toggleFullscreen(): void {
    if (!this.tv && this.playing) this.setFullscreen(!this.fullscreen);
  }

  enterTvFullscreen(): void {
    if (!this.tv) return;
    // Source attempts use stop(true), which keeps the native fullscreen flag while a fallback opens.
    this.fullscreen = true;
    void globalThis.lantern?.fullscreen(true).catch(() => undefined);
  }

  showControlsForRemote = (): void => {
    const hidden = this.host.classList.contains("lantern-controls-hidden");
    this.revealControls();
    if (this.tv && hidden && !this.pauseButton.disabled) this.pauseButton.focus({ preventScroll: true });
  };

  dismissControlsForBack(): boolean {
    const options = !this.tv && this.host.querySelector<HTMLButtonElement>('[data-phone-options][aria-expanded="true"]');
    if (options) { options.click(); return true; }
    if (!this.tv) return this.leaveFullscreen();
    if (this.tvOptions?.close() || this.tvTimeline?.cancel()) {
      this.scheduleHide();
      return true;
    }
    if (!this.playing || this.host.classList.contains("lantern-controls-hidden")) return false;
    this.hideTvControls();
    return true;
  }

  private leaveFullscreen(): boolean {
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
    if (this.fullscreenButton) {
      this.fullscreenButton.setAttribute("aria-pressed", String(value));
      this.fullscreenButton.setAttribute("aria-label", value ? "Exit fullscreen" : "Fullscreen");
      this.fullscreenButton.title = value ? "Exit fullscreen (F)" : "Fullscreen (F)";
    }
    this.revealControls();
  }

  private revealControls = () => {
    this.host.classList.remove("lantern-controls-hidden");
    this.scheduleHide();
  };

  private scheduleHide(): void {
    clearTimeout(this.hideTimer);
    if (this.fullscreen && this.playing && !this.host.classList.contains("lantern-controls-hidden")) {
      this.hideTimer = setTimeout(this.hideControls, this.tv ? TV_CONTROLS_IDLE_MS : FULLSCREEN_CONTROLS_IDLE_MS);
    }
  }

  private revealFromKey = (event: KeyboardEvent) => {
    if (this.tv) {
      if (event.key === "Escape" || event.key === "Backspace" || event.key === "BrowserBack" || event.key === "GoBack" || event.key === "XF86Back") return;
      if (this.host.classList.contains("lantern-controls-hidden")) {
        // The TV navigator still handles transport shortcuts while the controls are hidden.
        if (event.key === "ArrowUp" || event.key === "ArrowDown") {
          this.showControlsForRemote();
          if (event.key === "ArrowUp") this.tvTimeline?.focus();
          event.preventDefault();
          event.stopImmediatePropagation();
        }
        return;
      }
      if (this.tvTimeline?.handleKey(event.key)) {
        event.preventDefault();
        event.stopImmediatePropagation();
      }
    }
    this.revealControls();
  };

  private hideTvControls(): void {
    clearTimeout(this.hideTimer);
    this.host.classList.add("lantern-controls-hidden");
    this.host.focus({ preventScroll: true });
  }

  private hideControls = () => {
    if (this.tv) {
      if (this.tvOptions?.isOpen() || this.tvTimeline?.isPreviewing()) this.scheduleHide();
      else this.hideTvControls();
      return;
    }
    const interactive = "button:focus-visible, input:focus-visible, select:focus-visible, input:active";
    const selectOpen = CSS.supports("selector(select:open)") && this.host.querySelector("select:open");
    if (this.dragging || selectOpen || this.host.querySelector(interactive + ', [data-phone-options][aria-expanded="true"]')) {
      this.scheduleHide();
      return;
    }
    this.host.classList.add("lantern-controls-hidden");
  };

  sync(status: MpvStatus): void {
    if (this.tv) {
      const panel = this.host.querySelector<HTMLElement>("[data-stream-stats]");
      if (panel) panel.textContent = streamSummary(status.streamStats);
    }
    const wasPlaying = this.playing;
    this.playing = status.state === "playing";
    if (this.tv) {
      if (wasPlaying !== this.playing) this.scheduleHide();
    } else if (this.fullscreen !== (status.fullscreen === true)) this.updateFullscreen(status.fullscreen === true);
    else if (wasPlaying !== this.playing) this.revealControls();
    // The embedded mpv child can own mouse messages, so also sample the Windows cursor.
    const pointer = status.pointer;
    if (!this.tv && this.fullscreen && pointer && (pointer.x !== this.pointer?.x || pointer.y !== this.pointer?.y)) {
      this.revealControls();
    }
    this.pointer = pointer;
    this.pauseButton.disabled = this.volume.disabled = !this.playing;
    if (this.fullscreenButton) this.fullscreenButton.disabled = !this.playing;
    this.updatePause(status.paused === true);
    if (status.sleep) {
      this.sleepTimer.value = String(status.sleep.option);
      this.sleepRemaining.textContent = status.sleep.deadline
        ? time(Math.ceil((status.sleep.deadline - Date.now()) / 1000))
        : status.sleep.option === "end" ? "Closes at end" : "";
    }
    this.sleepTimer.disabled = !this.playing && this.sleepTimer.value === "off";
    this.subtitleSize.disabled = !this.playing;

    const duration = (status.durationMs ?? 0) / 1000;
    const position = (status.positionMs ?? 0) / 1000;
    if (this.tvTimeline) this.tvTimeline.sync(Math.max(0, duration), position, status.seekable !== false);
    if (this.timeline) {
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
    }
    this.duration.textContent = duration > 0 ? time(duration) : "—";
    if (this.volume !== document.activeElement && status.volume !== undefined) this.volume.value = String(status.volume);

    const tracks = status.tracks ?? [];
    const signature = JSON.stringify(tracks);
    if (signature === this.trackList) {
      this.tvOptions?.refresh();
      return;
    }
    this.trackList = signature;
    for (const [type, select] of [["audio", this.audio], ["sub", this.subtitles]] as const) {
      const available = tracks.filter((track) => track.type === type);
      const choices = type === "sub" ? [new Option("Off", "no")] : [];
      for (const track of available) {
        let label = track.title || track.lang || "Track " + track.id;
        if (globalThis.lantern?.platform === "android" && type === "sub") {
          const language = subtitleLanguage(track.lang)?.[1] || track.lang;
          const title = track.forced && !/\bforced\b/i.test(track.title)
            ? "Forced for foreign language" : track.title;
          label = language && title && !title.toLowerCase().includes(language.toLowerCase())
            ? `${language} · ${title}` : title || language || label;
        }
        choices.push(new Option(label, String(track.id)));
      }
      if (!choices.length) choices.push(new Option("—", ""));
      select.length = 0;
      for (const choice of choices) select.add(choice);
      const selected = available.find((track) => track.selected);
      if (selected) select.value = String(selected.id);
      select.disabled = !available.length;
    }
    this.tvOptions?.refresh();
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
    if (opening) this.sync({ state: "idle", fullscreen: this.fullscreen });
    const external = this.host.querySelector<HTMLButtonElement>('[data-native-action="external"]');
    if (external) external.disabled = opening;
  }

  updatePause(paused: boolean): void {
    const label = paused ? "Play" : "Pause";
    if (this.pauseButton.getAttribute("aria-label") === label && this.pauseButton.title) return;
    this.pauseButton.innerHTML = icon(paused ? "play" : "pause");
    this.pauseButton.setAttribute("aria-label", label);
    this.pauseButton.title = label + " (Space)";
  }
}

function markup(title: string, skip: number, tv: boolean): string {
  return `
  <header class="lantern-playback-header">
    <button class="lantern-playback-back" data-native-action="close">${icon("back")} Back</button>
    <span class="lantern-source-counter" data-native-source hidden></span>
    <h1>${escapeHtml(title)}</h1>
    ${tv ? '<div data-stream-stats></div>' : ""}
  </header>
  <div class="lantern-video" data-native-video aria-label="Video"></div>
  ${tv ? '<p class="lantern-tv-playback-status" role="status" data-native-status></p>' : ""}
  <section class="lantern-player-controls" aria-label="Playback controls">
    ${tv ? "" : '<p role="status" data-native-status></p>'}
    <div class="lantern-player-timeline">
      <span data-native-elapsed>0:00</span>
      ${tv ? `<div class="lantern-tv-playback-slider" data-tv-playback-position role="slider" tabindex="-1"
        aria-label="Playback position" aria-disabled="true" aria-valuemin="0" aria-valuemax="0" aria-valuenow="0"
        aria-describedby="lantern-tv-playback-seek-hint">
        <div class="lantern-tv-playback-track"><progress max="1" value="0" aria-hidden="true"></progress></div>
      </div>` : '<input type="range" min="0" max="1" step="0.1" value="0" data-native-position aria-label="Playback position" disabled>'}
      <span data-native-duration>—</span>
      ${tv ? '<span class="lantern-tv-playback-seek-hint" id="lantern-tv-playback-seek-hint">Left / Right to seek · Select to jump</span>' : ''}
    </div>
    <div class="lantern-player-actions">
      <div class="lantern-player-buttons">
        <button data-native-action="back10" aria-label="Back ${skip} seconds" title="Back ${skip} seconds">${icon("rewind")}<small>${skip}</small></button>
        <button class="lantern-player-pause" data-native-action="pause" aria-label="Pause" disabled>${icon("pause")}</button>
        <button data-native-action="fwd10" aria-label="Forward ${skip} seconds" title="Forward ${skip} seconds">${icon("fast-forward")}<small>${skip}</small></button>
        ${!tv && globalThis.lantern?.platform === "android"
          ? '<button data-phone-options aria-expanded="false" aria-controls="playback-settings">Options</button>' : ""}
      </div>
      <div class="lantern-player-settings" id="playback-settings">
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
        <label>Audio <select data-native-audio aria-label="Audio track" disabled><option>—</option></select></label>
        <label>Subtitles <select data-native-subtitles aria-label="Subtitles" disabled><option>Off</option></select></label>
        <label class="lantern-subtitle-size">Subtitle size
          <input type="range" min="${SUB_MIN}" max="${SUB_MAX}" step="0.05" value="1" data-native-subtitle-size aria-label="Subtitle size" disabled>
          <output data-native-subtitle-size-output>100%</output>
        </label>
        ${globalThis.lantern?.aspectRatio ? `<label>Aspect ratio <select data-native-aspect aria-label="Aspect ratio">
          ${ASPECT_OPTIONS.map(([ratio, label]) => `<option value="${ratio}">${label}</option>`).join("")}
        </select></label>` : ""}
        ${globalThis.lantern?.playExternal ? '<button data-native-action="external" disabled>External player</button>' : ""}
        ${tv ? "" : `<button data-native-action="fullscreen" aria-label="Fullscreen" aria-pressed="false" title="Fullscreen (F)" disabled>${icon("fullscreen")}</button>`}
      </div>
    </div>
  </section>`;
}
