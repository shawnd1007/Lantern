export function openTvCatalogDialog(trigger: HTMLButtonElement, title: string) {
  if (document.querySelector("[data-tv-catalog-picker]")) return;
  const dialog = document.createElement("section");
  dialog.setAttribute("data-tv-catalog-picker", "");
  dialog.setAttribute("role", "dialog");
  dialog.setAttribute("aria-modal", "true");
  dialog.setAttribute("aria-label", title);
  const panel = document.createElement("div");
  panel.className = "tv-catalog-picker-panel";
  const header = document.createElement("header");
  const heading = document.createElement("h2");
  heading.textContent = title;
  const done = document.createElement("button");
  done.type = "button";
  done.className = "chip";
  done.textContent = "Done";
  done.setAttribute("data-tv-catalog-done", "");
  header.append(heading, done);
  panel.append(header);
  dialog.append(panel);

  function close(): void {
    const focused = document.activeElement;
    if (focused instanceof HTMLElement && dialog.contains(focused)) focused.blur();
    dialog.remove();
    trigger.setAttribute("aria-expanded", "false");
    trigger.focus({ preventScroll: true });
  }

  done.onclick = close;
  document.body.append(dialog);
  trigger.setAttribute("aria-expanded", "true");
  return { panel, close };
}

/** Keep catalog filters in the page so the D-pad never enters the WebView's native picker. */
export function enhanceTvCatalogSelect(
  field: HTMLSelectElement,
  title: string,
  id = field.id + "-tv",
): (() => void) | undefined {
  if (!document.documentElement.classList.contains("lantern-android-tv")) return;
  const label = field.closest("label");
  if (!label) return;

  const trigger = document.createElement("button");
  const name = document.createElement("span");
  const value = document.createElement("span");
  trigger.type = "button";
  trigger.id = id;
  trigger.dataset.tvKey = field.id || id;
  trigger.className = "chip tv-catalog-picker-button";
  trigger.setAttribute("aria-haspopup", "dialog");
  trigger.setAttribute("aria-expanded", "false");
  name.textContent = title;
  value.className = "tv-catalog-picker-value";
  trigger.append(name, value);
  label.classList.add("tv-catalog-native-field");
  label.before(trigger);

  function refresh(): void {
    value.textContent = field.options[field.selectedIndex]?.text ?? "";
  }

  trigger.onclick = () => {
    const options = Array.from(field.options).filter((option) => !option.disabled);
    if (!options.length) return;
    const popup = openTvCatalogDialog(trigger, title);
    if (!popup) return;
    const list = document.createElement("div");
    list.className = "tv-catalog-picker-list";
    let selected: HTMLButtonElement | undefined;
    for (const option of options) {
      const choice = document.createElement("button");
      choice.type = "button";
      choice.className = "chip";
      choice.textContent = option.text;
      choice.setAttribute("aria-pressed", String(option.selected));
      if (option.selected) selected = choice;
      choice.onclick = () => {
        const changed = field.value !== option.value;
        popup.close();
        if (!changed) return;
        field.value = option.value;
        field.dispatchEvent(new Event("change", { bubbles: true }));
        refresh();
      };
      list.append(choice);
    }

    popup.panel.append(list);
    const initial = selected ?? list.querySelector("button");
    initial?.focus();
    initial?.scrollIntoView({ block: "nearest" });
  };

  refresh();
  return refresh;
}

/** Use Select release to open the TV keyboard and keep Back in the dialog until it closes. */
export function enhanceTvSearchForm(host: HTMLElement): void {
  if (!document.documentElement.classList.contains("lantern-android-tv")) return;
  const form = host.querySelector<HTMLFormElement>("#search-form");
  const input = form?.querySelector<HTMLInputElement>("#search-input");
  if (!form || !input) return;

  const controls = document.createElement("div");
  controls.className = "catalog-tv-search";
  controls.innerHTML = `<button type="button" class="chip tv-catalog-picker-button" id="search-tv"
    data-tv-open-ime aria-haspopup="dialog" aria-expanded="false">
    <span>Search titles</span><span class="tv-catalog-picker-value"></span></button>
    <button type="button" class="chip" id="search-clear-tv">Clear</button>`;
  const trigger = controls.querySelector<HTMLButtonElement>("#search-tv")!;
  const label = trigger.querySelector<HTMLElement>(".tv-catalog-picker-value")!;
  const clear = controls.querySelector<HTMLButtonElement>("#search-clear-tv")!;
  form.hidden = true;
  form.before(controls);

  const refresh = () => {
    label.textContent = input.value;
    clear.hidden = !input.value;
  };

  const submit = (query: string) => {
    input.value = query.trim();
    form.dispatchEvent(new Event("submit", { bubbles: true, cancelable: true }));
    refresh();
  };

  clear.onclick = () => {
    submit("");
    trigger.focus({ preventScroll: true });
  };

  trigger.onclick = () => {
    const popup = openTvCatalogDialog(trigger, "Search movies and series");
    if (!popup) return;
    const editor = document.createElement("form");
    editor.className = "search-form tv-catalog-search-form";
    editor.innerHTML = `<input type="search" class="search-input" aria-label="Title"
      enterkeyhint="search" autocomplete="off"><button class="chip" type="submit">Search</button>`;
    const field = editor.querySelector("input")!;
    field.value = input.value;
    const submitEditor = (event: Event) => {
      event.preventDefault();
      popup.close();
      submit(field.value);
    };
    editor.onsubmit = submitEditor;
    field.onkeydown = (event) => {
      if (event.key === "Enter" && !event.isComposing && !event.repeat) submitEditor(event);
    };
    popup.panel.append(editor);
    field.focus({ preventScroll: true });
  };

  refresh();
}
