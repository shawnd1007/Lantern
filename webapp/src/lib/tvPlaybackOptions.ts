type Field = HTMLSelectElement | HTMLInputElement;

interface Choice {
  value: string;
  label: string;
}

interface Control {
  field: Field;
  title: string;
  button: HTMLButtonElement;
  valueLabel: HTMLSpanElement;
}

const OPTIONS = [
  ["[data-native-sleep]", "Sleep timer"],
  ["[data-native-volume]", "Volume"],
  ["[data-native-audio]", "Audio track"],
  ["[data-native-subtitles]", "Subtitles"],
  ["[data-native-subtitle-size]", "Subtitle size"],
  ["[data-native-aspect]", "Aspect ratio"],
] as const;

function percent(value: string | number, multiplier: number): string {
  return `${Math.round(Number(value) * multiplier)}%`;
}

function choices(field: Field): Choice[] {
  if (field instanceof HTMLSelectElement) {
    return Array.from(field.options)
      .filter((option) => !option.disabled && option.value !== "")
      .map((option) => ({ value: option.value, label: option.text }));
  }
  const volume = field.hasAttribute("data-native-volume");
  const multiplier = volume ? 1 : 100;
  const values = new Set<number>([Number(field.min), Number(field.max), field.valueAsNumber]);
  for (let value = 0; value <= Number(field.max) * multiplier; value += volume ? 10 : 5) {
    if (value / multiplier >= Number(field.min)) values.add(value / multiplier);
  }
  return Array.from(values).sort((a, b) => a - b)
    .map((value) => ({ value: String(value), label: percent(value, multiplier) }));
}

function displayValue(field: Field): string {
  if (field instanceof HTMLSelectElement) return field.options[field.selectedIndex]?.text ?? "—";
  return percent(field.value, field.hasAttribute("data-native-volume") ? 1 : 100);
}

/** WebView can route remote arrows into native pickers before the page receives them. On TVs, use
 *  ordinary buttons and keep the same backing fields so playback and preference updates still share
 *  the phone/Windows handlers. */
export class TvPlaybackOptions {
  private readonly host: HTMLElement;
  private readonly controls: Control[] = [];
  private readonly dialog = document.createElement("section");
  private readonly heading = document.createElement("h2");
  private readonly list = document.createElement("div");
  private active: Control | null = null;

  constructor(host: HTMLElement) {
    this.host = host;

    this.dialog.hidden = true;
    this.dialog.id = "lantern-tv-playback-options";
    this.dialog.className = "lantern-tv-playback-options";
    this.dialog.setAttribute("data-tv-options-dialog", "");
    this.dialog.setAttribute("role", "dialog");
    this.dialog.setAttribute("aria-modal", "true");
    this.heading.id = "lantern-tv-playback-options-title";
    this.dialog.setAttribute("aria-labelledby", this.heading.id);
    const header = document.createElement("header");
    const done = document.createElement("button");
    done.type = "button";
    done.textContent = "Done";
    done.onclick = () => { this.close(); };
    header.append(this.heading, done);
    this.list.className = "lantern-tv-choice-list";
    this.dialog.append(header, this.list);
    host.querySelector(".lantern-player-controls")!.append(this.dialog);

    for (const [selector, title] of OPTIONS) {
      const field = host.querySelector<Field>(selector);
      if (!field) continue;
      const button = document.createElement("button");
      button.type = "button";
      button.className = "lantern-tv-playback-option";
      button.setAttribute("aria-haspopup", "dialog");
      button.setAttribute("aria-controls", this.dialog.id);
      button.setAttribute("aria-expanded", "false");
      const label = document.createElement("span");
      label.textContent = title;
      const valueLabel = document.createElement("span");
      valueLabel.className = "lantern-tv-playback-option-value";
      button.append(label, valueLabel);
      const control = { field, title, button, valueLabel };
      button.onclick = () => this.open(control);
      field.closest("label")!.replaceWith(button);
      this.controls.push(control);
    }
    this.refresh();
  }

  refresh(): void {
    for (const { field, button, valueLabel } of this.controls) {
      if (button.disabled !== field.disabled) button.disabled = field.disabled;
      const value = displayValue(field);
      if (valueLabel.textContent !== value) valueLabel.textContent = value;
    }
    if (this.active?.field.disabled) this.close();
    // The player can report the selected track after this menu was opened,
    // particularly when an add-on delivers subtitles after playback starts.
    if (this.active?.field.hasAttribute("data-native-subtitles")) {
      const field = this.active.field;
      const available = choices(field);
      const buttons = Array.from(this.list.querySelectorAll("button"));
      if (available.length !== buttons.length || available.some((choice, i) =>
        choice.value !== buttons[i].value || choice.label !== buttons[i].textContent)) {
        const focused = buttons.find(button => button === document.activeElement);
        this.populate(this.active, available, focused);
      } else {
        for (const button of buttons) button.setAttribute("aria-pressed", String(button.value === field.value));
      }
    }
  }

  isOpen(): boolean {
    return this.active !== null;
  }

  close(): boolean {
    const control = this.active;
    if (!control) return false;
    this.active = null;
    this.dialog.hidden = true;
    this.host.classList.remove("lantern-tv-options-open");
    control.button.setAttribute("aria-expanded", "false");
    control.button.focus({ preventScroll: true });
    return true;
  }

  dispose(): void {
    this.close();
    this.dialog.remove();
  }

  private open(control: Control): void {
    if (this.active) return;
    const available = choices(control.field);
    if (!available.length) return;
    this.active = control;
    this.heading.textContent = control.title;
    this.host.classList.add("lantern-tv-options-open");
    this.dialog.hidden = false;
    control.button.setAttribute("aria-expanded", "true");
    this.populate(control, available);
  }

  private populate(control: Control, available: Choice[], focused?: HTMLButtonElement): void {
    this.list.textContent = "";
    let selected: HTMLButtonElement | null = null;
    let restore: HTMLButtonElement | null = null;
    for (const choice of available) {
      const option = document.createElement("button");
      option.type = "button";
      option.value = choice.value;
      option.textContent = choice.label;
      if (focused?.value === choice.value && focused.textContent === choice.label) restore = option;
      const active = control.field.value === choice.value;
      option.setAttribute("aria-pressed", String(active));
      if (active) selected = option;
      option.onclick = () => {
        // Recheck in case playback changed source while the menu was open.
        if (!control.field.disabled && choices(control.field).some(({ value }) => value === choice.value)) {
          control.field.value = choice.value;
          if (control.field instanceof HTMLInputElement) control.field.dispatchEvent(new Event("input"));
          control.field.dispatchEvent(new Event("change"));
          this.refresh();
        }
        this.close();
      };
      this.list.append(option);
    }
    if (!this.dialog.contains(document.activeElement)) {
      (restore ?? selected ?? this.list.querySelector("button"))?.focus();
    }
  }
}
