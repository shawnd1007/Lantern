/** A DOM slider keeps D-pad events in the renderer instead of the WebView's native range control. */
export class TvPlaybackTimeline {
  private readonly slider: HTMLElement;
  private readonly elapsed: HTMLElement;
  private readonly formatTime: (seconds: number) => string;
  private readonly progress: HTMLProgressElement;
  private duration = 0;
  private position = 0;
  private enabled = false;
  private preview: number | null = null;

  constructor(slider: HTMLElement, elapsed: HTMLElement, formatTime: (seconds: number) => string) {
    this.slider = slider;
    this.elapsed = elapsed;
    this.formatTime = formatTime;
    this.progress = slider.querySelector("progress")!;
    slider.onblur = () => { this.cancel(); };
    slider.onclick = () => this.commit();
  }

  sync(duration: number, position: number, seekable: boolean): void {
    this.duration = duration;
    this.position = Math.min(duration, Math.max(0, position));
    this.enabled = seekable && duration > 0;
    if (!this.enabled) this.preview = null;
    else if (this.preview !== null) this.preview = Math.min(duration, this.preview);
    this.slider.tabIndex = this.enabled ? 0 : -1;
    this.slider.setAttribute("aria-disabled", String(!this.enabled));
    this.render();
  }

  focus(): void {
    if (this.enabled) this.slider.focus({ preventScroll: true });
  }

  isPreviewing(): boolean {
    return this.preview !== null;
  }

  handleKey(key: string): boolean {
    if (document.activeElement !== this.slider || !this.enabled) return false;
    const step = Math.max(10, Math.ceil(this.duration / 100));
    const from = this.preview ?? this.position;
    let target: number;
    switch (key) {
      case "ArrowLeft": target = from - step; break;
      case "ArrowRight": target = from + step; break;
      case "Home": target = 0; break;
      case "End": target = this.duration; break;
      default: return false;
    }
    this.preview = Math.max(0, Math.min(target, this.duration));
    this.render();
    return true;
  }

  cancel(): boolean {
    if (this.preview === null) return false;
    this.preview = null;
    this.render();
    return true;
  }

  private commit(): void {
    if (this.preview === null) return;
    this.position = this.preview;
    this.preview = null;
    this.render();
    void globalThis.lantern?.seekTo(this.position).catch(() => undefined);
  }

  private render(): void {
    const shown = this.preview ?? this.position;
    const time = this.formatTime(shown);
    this.progress.max = this.duration || 1;
    this.progress.value = shown;
    this.slider.style.setProperty("--playback-progress", `${this.duration ? shown / this.duration * 100 : 0}%`);
    this.slider.setAttribute("aria-valuemax", String(this.duration));
    this.slider.setAttribute("aria-valuenow", String(shown));
    this.slider.setAttribute("aria-valuetext", `${time} of ${this.formatTime(this.duration)}`);
    this.elapsed.textContent = time;
  }
}
