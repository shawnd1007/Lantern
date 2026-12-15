// The APK owns the screens, library and playback queue. This file adapts its existing
// asynchronous Android TV message contract to a local, main-frame-only tvOS host.
(() => {
  const handler = window.webkit.messageHandlers.lantern;
  const pageID = crypto.randomUUID();
  let next = 0;
  const waiting = new Map();
  function call(operation, ...args) {
    const id = ++next;
    return new Promise((resolve, reject) => {
      waiting.set(id, { resolve, reject });
      handler.postMessage({ pageID, id, operation, args });
    });
  }
  window.lanternTVReply = ({ page, id, ok, value }) => {
    if (page !== pageID) return;
    const promise = waiting.get(id);
    if (!promise) return;
    waiting.delete(id);
    if (ok) promise.resolve(value);
    else promise.reject(new Error(value));
  };

  function connectPreferences() {
    const preferences = window.lanternTVWebPreferences;
    delete window.lanternTVWebPreferences;
    if (!preferences) return;
    const { keys, saved, fallback } = preferences;
    const storage = window.localStorage;
    const { setItem, removeItem, clear } = Storage.prototype;
    const tracked = new Set(keys);
    function persist(values) {
      void call("saveWebPreferences", values).catch(() => {});
    }
    for (const key of keys) {
      const existing = storage.getItem(key);
      if (existing !== null && !Object.hasOwn(fallback, key)) {
        if (existing !== saved[key]) persist({ [key]: existing });
        continue;
      }
      const value = Object.hasOwn(saved, key) ? saved[key] : fallback[key];
      if (typeof value !== "string") continue;
      setItem.call(storage, key, value);
      if (!Object.hasOwn(saved, key)) persist({ [key]: value });
    }
    Storage.prototype.setItem = function (key, value) {
      setItem.call(this, key, value);
      if (this === storage && tracked.has(String(key))) persist({ [key]: storage.getItem(key) });
    };
    Storage.prototype.removeItem = function (key) {
      removeItem.call(this, key);
      if (this === storage && tracked.has(String(key))) persist({ [key]: null });
    };
    Storage.prototype.clear = function () {
      clear.call(this);
      if (this === storage) persist(Object.fromEntries(keys.map(key => [key, null])));
    };
  }
  // Seed and migrate storage before the bundled Fire renderer reads its settings.
  try { connectPreferences(); } catch { /* WebKit can deny Web Storage. */ }

  // This TV's choice stays separate from synced account and add-on settings.
  const playerKey = "lantern.tv.defaultPlayer.v1";
  const players = ["Built-in", "Infuse", "VLC"];
  window.lanternTVPlayer = {
    get current() {
      try {
        const value = localStorage.getItem(playerKey);
        if (players.includes(value)) return value;
      } catch { /* Storage can be disabled. */ }
      return players[0];
    },
    options() {
      return players.map(value => ({ value, label: value, on: value === this.current }));
    },
    select(value) {
      if (!players.includes(value)) return;
      try { localStorage.setItem(playerKey, value); }
      catch { window.alert("The default player could not be saved."); }
    },
  };

  async function invoke(op, args) {
    if (op !== "requestServiceCatalog") return call(op, ...args);
    return fireCatalog(args[0], navigator.language, async (url, request) => {
      const json = await call("catalogPost", url, request.body);
      return { ok: true, json: () => JSON.parse(json) };
    });
  }
  const port = {
    onmessage: null,
    async postMessage(message) {
      const { id, operation, args } = JSON.parse(message);
      // The APK expects export acknowledgement when the destination chooser opens.
      if (operation === "saveBackup") {
        void call(operation, ...args).then(ok => {
          if (ok === false) window.alert("The backup could not be saved.");
        }).catch(() => window.alert("The backup could not be saved."));
        port.onmessage?.({data: JSON.stringify({id,ok:true,value:true})});
        return;
      }
      let reply;
      try { reply = { id, ok: true, value: await invoke(operation, args) }; }
      catch (e) { reply = { id, ok: false, value: e.message }; }
      port.onmessage?.({ data: JSON.stringify(reply) });
    },
  };
  window.lanternAndroidTvNative = port;
  const editable = el => el instanceof HTMLTextAreaElement || el instanceof HTMLInputElement &&
    ["text", "search", "email", "password", "url", "tel", "number"].includes(el.type);
  async function edit(field) {
    const picker = field.closest(".tv-catalog-search-form")?.closest("[data-tv-catalog-picker]");
    picker?.setAttribute("data-native-editing", "");
    let value;
    try {
      value = await call("edit", field.getAttribute("aria-label") || field.placeholder || "Enter text", field.value, field.type === "password");
    } finally {
      picker?.removeAttribute("data-native-editing");
    }
    if (!field.isConnected) return;
    if (value === null) {
      // The Fire search form sits behind the native editor. Cancel both in one
      // step, letting the picker restore its opener without submitting a query.
      picker?.querySelector("[data-tv-catalog-done]")?.click();
      return;
    }
    field.value = value;
    field.dispatchEvent(new Event("input", { bubbles: true }));
    field.dispatchEvent(new Event("change", { bubbles: true }));
    if (field.closest(".tv-catalog-search-form")) field.form?.requestSubmit();
  }
  async function select(field) {
    const choices = [...field.options].filter(o => !o.disabled);
    const index = await call("choose", field.getAttribute("aria-label") || "Choose an option", choices.map(o => o.label));
    if (!field.isConnected || index === null || !choices[index]) return;
    field.value = choices[index].value;
    field.dispatchEvent(new Event("change", { bubbles: true }));
  }
  document.addEventListener("click", async e => {
    const field = e.target.closest("label.backup-import,input[data-import-backup]");
    if (!field) return;
    e.preventDefault();
    const input = field.matches("input") ? field : field.querySelector("input");
    const backup = await call("importBackup");
    if (!backup || !input.isConnected) return;
    const transfer = new DataTransfer();
    transfer.items.add(new File([backup], "lantern-backup.json", { type: "application/json" }));
    input.files = transfer.files;
    input.dispatchEvent(new Event("change", { bubbles: true }));
  }, true);

  function leaveEditorHorizontally(field, direction) {
    // Text editing happens on the system keyboard. On the Fire page, horizontal
    // presses can therefore move from an install field to Connect or the next field.
    const from = field.getBoundingClientRect();
    const y = (from.top + from.bottom) / 2;
    const x = (from.left + from.right) / 2;
    const root = field.closest('[role="dialog"], #detail-host.active, #main') || document;
    const candidates = [...root.querySelectorAll('button:not(:disabled),input:not(:disabled),select:not(:disabled),a[href]')]
      .filter(el => el !== field && !el.closest('[hidden],[inert]'))
      .map(el => ({ el, box: el.getBoundingClientRect() }))
      .filter(({box}) => box.width && box.top <= y && box.bottom >= y)
      .map(({el,box}) => ({el, distance:direction * ((box.left + box.right) / 2 - x)}))
      .filter(candidate => candidate.distance > 0)
      .sort((a,b) => a.distance - b.distance);
    candidates[0]?.el.focus();
  }

  const tabSelector = ".tabbar a[data-nav]";
  const navigationOverlay = "#player:not(.hidden), #detail-host.active, .ctx-menu, #lantern-tv-link-dialog, [data-tv-catalog-picker]:not([hidden]), [data-tv-options-dialog]:not([hidden]), .guided-setup";
  const visible = el => el && !el.closest("[hidden],[inert]") && el.getClientRects().length &&
    getComputedStyle(el).visibility !== "hidden";
  function focusTab(tab) {
    if (!visible(tab)) return false;
    // The Fire renderer reseats provisional tab focus as the first rails appear.
    // A neutral keydown tells it to keep the remote's focus without activating anything.
    tab.dispatchEvent(new KeyboardEvent("keydown", { key: "Unidentified", bubbles: true }));
    tab.focus({ preventScroll: true });
    return document.activeElement === tab;
  }
  function focusCurrentTab() {
    return focusTab(document.querySelector(`${tabSelector}[aria-current="page"], ${tabSelector}.active`) ||
      document.querySelector(tabSelector));
  }

  // The native UIView owns keyboard focus on tvOS. WebKit still updates
  // activeElement but doesn't always emit focusin or paint its :focus styles.
  let marked;
  function markFocus() {
    const el = document.activeElement;
    const next = el && el !== document.body && el !== document.documentElement ? el : null;
    if (next === marked) return;
    marked?.removeAttribute("data-lantern-focus");
    next?.setAttribute("data-lantern-focus", "");
    marked = next;
  }

  function enterContent() {
    const first = document.querySelector(`#main :is(
      .home-browse .chip, [data-directory-type][aria-current=page], #search-tv,
      .genre-board-head [data-tv-key=genre-jump], .library-collection[aria-pressed=true],
      .addons-head .chip, .profile-chip.selected, .discover .type-switch .selected
    )`);
    if (!visible(first)) return false;
    first.focus({preventScroll: true});
    first.scrollIntoView({block: "nearest", inline: "nearest"});
    return document.activeElement === first;
  }

  function moveInDirectory(field, key) {
    if (key !== "ArrowUp" && key !== "ArrowDown") return false;
    const directory = field?.closest(".streaming-directory");
    if (!directory) return false;
    const cards = [...directory.querySelectorAll(".streaming-directory-card")];
    if (!cards.length) return false;
    // The fixed header is visually closer than an offscreen row. Follow the
    // actual grid tracks, including after text scaling changes the column count.
    const index = cards.indexOf(field);
    let target = cards[0];
    if (index >= 0) {
      const secondRow = cards.findIndex(card => card.offsetTop !== cards[0].offsetTop);
      const columns = secondRow === -1 ? cards.length : secondRow;
      if (key === "ArrowUp") {
        target = cards[index - columns] || directory.querySelector("[data-directory-type][aria-current=page]");
      } else {
        if ((Math.floor(index / columns) + 1) * columns >= cards.length) return true;
        target = cards[Math.min(index + columns, cards.length - 1)];
      }
    } else if (key !== "ArrowDown" || !field.matches("[data-directory-type]")) return false;
    if (!target) return false;
    target.focus({preventScroll: true});
    if (index < 0 || target.matches("[data-directory-type]")) window.scrollTo(0, 0);
    else target.scrollIntoView({block: "nearest", inline: "nearest"});
    return true;
  }

  let initialTabPending = true;
  let openingTab = null;
  window.lanternTVKey = key => {
    openingTab = null;
    handleKey(key);
    markFocus();
    queue();
  };
  function handleKey(key) {
    if (key === "Back") {
      if (document.querySelector("#player:not(.hidden)")) { window.lanternAndroidRemote?.("back"); return; }
      const handled = window.lanternAndroidBack?.();
      if (!handled && history.length > 1) history.back();
      else if (!handled) location.hash = "#/";
      return;
    }
    if (key === "PlayPause" || key === "ContextMenu") {
      window.lanternAndroidRemote?.(key === "PlayPause" ? "playpause" : "menu");
      return;
    }
    const overlay = document.querySelector(navigationOverlay);
    if (!overlay && (initialTabPending || document.activeElement === document.body)) {
      if (!focusCurrentTab()) return;
      initialTabPending = false;
    }
    const field = document.activeElement;
    const tab = field?.closest(tabSelector);
    // Scrolled content can geometrically sit above the fixed header.
    if (tab && !overlay && key === "ArrowUp") return;
    if (tab && !overlay && key === "Enter") {
      if (location.hash !== tab.hash) openingTab = tab;
      tab.click();
      return;
    }
    if (tab && !overlay && (key === "ArrowLeft" || key === "ArrowRight")) {
      const tabs = [...document.querySelectorAll(tabSelector)].filter(visible);
      const next = tabs[tabs.indexOf(tab) + (key === "ArrowRight" ? 1 : -1)];
      focusTab(next);
      return;
    }
    if (tab && !overlay && key === "ArrowDown" && enterContent()) return;
    if (!overlay && moveInDirectory(field, key)) return;
    if (key === "ArrowUp" && !overlay && field?.closest(".home-browse, .streaming-directory .catalog-view-switch, .genre-board-head, .catalog-tv-search, .library-collection, .addons-head, .profile-chip")) {
      focusCurrentTab();
      return;
    }
    if (editable(field) && (key === "ArrowLeft" || key === "ArrowRight")) {
      leaveEditorHorizontally(field, key === "ArrowRight" ? 1 : -1);
      return;
    }
    if (key === "Enter" && editable(field)) { void edit(field); return; }
    if (key === "Enter" && field instanceof HTMLSelectElement) { void select(field); return; }
    if (field instanceof HTMLInputElement && field.type === "range" && ["ArrowLeft","ArrowRight"].includes(key)) {
      if (key === "ArrowLeft") field.stepDown(); else field.stepUp();
      field.dispatchEvent(new Event("input", { bubbles:true }));
      field.dispatchEvent(new Event("change", { bubbles:true }));
      return;
    }
    const event = type => new KeyboardEvent(type, { key, code: key, bubbles:true, cancelable:true });
    field?.dispatchEvent(event("keydown"));
    (document.activeElement || document).dispatchEvent(event("keyup"));
    if (key === "ArrowUp" && !tab && !overlay &&
        (document.activeElement === field || document.activeElement?.matches(tabSelector))) {
      focusCurrentTab();
    }
    if (key === "Enter" && field?.hasAttribute("data-tv-open-ime") && editable(document.activeElement))
      void edit(document.activeElement);
  }

  // The remote surface is the tvOS accessibility element. Only send the visible control's
  // accessible name; text-field contents and configured manifest addresses stay in the page.
  let last = "", queued = false;
  function labelServices() {
    // Use a service's actual name for VoiceOver, excluding the logo fallback.
    // Differentiate e.g. Sky Go and SonyLIV when artwork isn't available.
    for (const card of document.querySelectorAll(".streaming-directory-card:not([aria-label])")) {
      const logo = card.querySelector(".streaming-directory-logo");
      const name = logo?.nextElementSibling?.textContent.trim();
      if (!name) continue;
      card.setAttribute("aria-label", name);
      const words = name.match(/[A-Z]+(?=[A-Z][a-z]|\b)|[A-Z]?[a-z]+|[0-9]+/g);
      if (words?.length > 1 && logo.firstChild?.nodeType === Node.TEXT_NODE) {
        logo.firstChild.nodeValue = (words[0][0] + words[1][0]).toUpperCase();
      }
    }
  }
  function report() {
    queued = false;
    const ready = !!document.querySelector(tabSelector);
    const overlay = document.querySelector(navigationOverlay);
    if (initialTabPending && ready && document.querySelector("#main")?.childElementCount &&
        (overlay || focusCurrentTab())) {
      initialTabPending = false;
    }
    if (overlay?.matches(".guided-setup") && document.activeElement?.matches(tabSelector) &&
        !document.querySelector('[role="dialog"], .ctx-menu')) {
      overlay.querySelector("[data-guided-finish]:not(:disabled), [data-guided-later]")?.focus();
    }
    labelServices();
    markFocus();
    const el = document.activeElement;
    const importButton = document.querySelector("label.backup-import");
    if (importButton && !importButton.hasAttribute("tabindex")) importButton.tabIndex = 0;
    const about = document.querySelectorAll(".settings-row-sub");
    for (const value of about) {
      if (value.textContent === "Media3 · Android") value.textContent = "mpv · Apple TV";
    }
    const label = (!marked ? "Lantern Player" : el.getAttribute("aria-label") || (editable(el) ?
      (el.labels?.[0]?.innerText || el.placeholder) : el?.innerText) || "Lantern Player").trim();
    const state = { ready, focus: label.slice(0,140),
      home: (!location.hash || location.hash === "#/") && !overlay,
      page: document.querySelector("#detail-host.active h1,#main h1,main h1")?.textContent || "Home" };
    const value = JSON.stringify(state);
    if (value !== last) { last = value; handler.postMessage({ operation:"screen", args:[state] }); }
  }
  function queue() { if (!queued) { queued = true; requestAnimationFrame(report); } }
  document.addEventListener("DOMContentLoaded", () => {
    new MutationObserver(queue).observe(document.body,{ subtree:true,childList:true,attributes:true,attributeFilter:["class","hidden"] });
    document.addEventListener("focusin",queue);
    window.addEventListener("hashchange", () => {
      // Fire resets its initial focus on each route. Keep a tab selected by
      // the viewer stable while the new page's rails are still arriving.
      const tab = openingTab;
      if (tab) requestAnimationFrame(() => {
        // A subsequent press takes priority over a late render.
        if (openingTab !== tab) return;
        openingTab = null;
        if (tab.hash === location.hash && !document.querySelector(navigationOverlay)) {
          focusTab(tab);
          markFocus();
          queue();
        }
      });
      queue();
    });
    queue();
  });
})();
