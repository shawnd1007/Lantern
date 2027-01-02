import type { Addon } from "../lib/types";
import { addAddon, beginQuickSetup, installQuickSetupAddons, quickScope } from "../lib/store";
import { dismissGuidedSetup, guidedAddonIssue, guidedOptions, type GuidedAddon } from "../lib/guided-setup";
import { icon } from "../lib/icons";
import { navigate } from "../lib/router";

const steps = ["metadata", "streams"] as const;

function setupInstructions(kind: GuidedAddon): string {
  if (kind === "metadata") return `<ol>
    <li>Open ElfHosted and choose the catalogs and language you want.</li>
    <li>Use <strong>Save Configuration</strong>, choose <strong>Install</strong>, and copy your install link.</li>
  </ol>`;
  return `<ol>
    <li>Open ElfHosted and choose a debrid template if one is offered. In <strong>Services</strong>, enable the service that issued your key and enter it on ElfHosted.</li>
    <li>Make sure <strong>Add-ons</strong> in AIOStreams has a source enabled. Choose <strong>Save &amp; Install</strong>, then copy the <strong>Manifest URL</strong> for Stremio.</li>
  </ol><p>Use Debridge when it’s the service you have. You can also paste a configured AIOStreams link from your own host.</p>`;
}

function setupCard(kind: GuidedAddon, ready: boolean): string {
  const option = guidedOptions[kind];
  return `<section class="guided-card" aria-labelledby="guided-${kind}">
    <h2 id="guided-${kind}">${option.name}</h2>
    <p>${kind === "metadata" ? "Catalogs, posters, descriptions, and episode details." : "Playback sources from one add-on connected to your debrid service."}</p>
    ${ready ? `<p class="watched-badge" data-guided-ready="${kind}">${icon("check")}<span>Connected</span></p>` : `
      ${setupInstructions(kind)}
      <a class="chip" href="${option.configureUrl}" target="_blank" rel="noopener noreferrer">Open ${option.name} on ElfHosted</a>
      <form data-guided-form="${kind}">
        <label for="guided-${kind}-url">${option.name} install link</label>
        <div class="guided-input"><input class="search-input" id="guided-${kind}-url" type="password" inputmode="url"
            autocomplete="off" spellcheck="false" required placeholder="Paste the generated link" />
          <button class="chip" type="submit">Connect</button></div>
        <p class="addon-error" role="alert" hidden></p>
      </form>`}
  </section>`;
}

export function renderGuidedSetup(host: HTMLElement, addons: Addon[], onInstalled: (addon: Addon) => void,
  onManaged: (addons: Addon[]) => void): void {
  if (!globalThis.lantern?.configureQuickSetup) return renderAdvanced(host, addons, onInstalled);
  if (!quickScope()) { navigate({ name: "addons" }); return; }
  const tv = document.documentElement.classList.contains("lantern-android-tv");
  let provider: "realdebrid" | "torbox" = "realdebrid";
  host.innerHTML = `<div class="guided-setup quick-setup">
    <header><h1 class="page-title">Welcome to Lantern</h1>
      <p>Choose a provider for this profile. You can also browse now and connect later in Add-ons.</p></header>
    <section class="guided-card">
      <div class="provider-choice" role="group" aria-label="Playback provider">
        <button class="chip" data-provider="realdebrid" aria-pressed="true">Real-Debrid</button>
        <button class="chip" data-provider="torbox" aria-pressed="false">TorBox</button>
      </div>
      <p data-instructions></p>
      <form data-quick-setup autocomplete="off" novalidate>
        <label for="quick-key">API key</label>
        <input class="search-input" id="quick-key" type="password" required autocomplete="off"
          autocapitalize="none" autocorrect="off" spellcheck="false" placeholder="Paste your API key" />
        <label class="quick-consent"><input type="checkbox" required data-quick-consent />
          <span>Allow Lantern to send this key to <strong data-recipient></strong>, Torrentio and ElfHosted AIOStreams to configure my account. Use only sources I have permission to access.</span></label>
        <button class="btn-primary" type="submit">Connect &amp; configure</button>
        <p class="addon-error" role="alert" hidden></p>
        <ul class="quick-results" aria-live="polite" hidden></ul>
      </form>
    </section>
    <footer class="guided-actions">
      <button type="button" class="chip" data-quick-advanced>Advanced setup</button>
      <button type="button" class="chip" data-quick-later>Set up later</button>
      <button type="button" class="btn-primary" data-quick-finish disabled>Open Lantern</button>
    </footer>
  </div>`;
  const form = host.querySelector<HTMLFormElement>("[data-quick-setup]")!;
  const input = form.querySelector<HTMLInputElement>("#quick-key")!;
  const consent = form.querySelector<HTMLInputElement>("[data-quick-consent]")!;
  const button = form.querySelector<HTMLButtonElement>("[type=submit]")!;
  const alert = form.querySelector<HTMLElement>("[role=alert]")!;
  const list = form.querySelector<HTMLUListElement>(".quick-results")!;
  const finish = host.querySelector<HTMLButtonElement>("[data-quick-finish]")!;
  const advanced = host.querySelector<HTMLButtonElement>("[data-quick-advanced]")!;
  const later = host.querySelector<HTMLButtonElement>("[data-quick-later]")!;
  const choices = Array.from(host.querySelectorAll<HTMLButtonElement>("[data-provider]"));
  function choose(next: typeof provider) {
    provider = next;
    form.reset();
    alert.hidden = list.hidden = finish.disabled = true;
    for (const choice of choices) choice.setAttribute("aria-pressed", String(choice.dataset.provider === next));
    const address = next === "torbox" ? "torbox.app/settings" : "real-debrid.com/apitoken";
    const name = next === "torbox" ? "TorBox" : "Real-Debrid";
    host.querySelector("[data-recipient]")!.textContent = name;
    host.querySelector("[data-instructions]")!.innerHTML = tv
      ? "Open <strong>" + address + "</strong> on your phone. Paste your key using the Fire TV or Google TV app."
      : 'Get your key at <a href="https://' + address + '" target="_blank" rel="noopener noreferrer">' + address + '</a>.';
    input.placeholder = "Paste your " + name + " API key";
  }
  choose(provider);
  for (const choice of choices) choice.onclick = () => {
    if (choice.dataset.provider !== provider) choose(choice.dataset.provider === "torbox" ? "torbox" : "realdebrid");
  };
  let left = false;
  const clear = () => { left = true; input.value = ""; };
  const leave = () => { clear(); dismissGuidedSetup(); location.replace("#/"); };
  finish.onclick = later.onclick = leave;
  advanced.onclick = () => {
    clear();
    renderAdvanced(host, addons, onInstalled);
    window.scrollTo(0, 0);
  };
  const issue = (message: string) => { alert.textContent = message; alert.hidden = false; };
  form.onsubmit = async event => {
    event.preventDefault();
    if (button.disabled || left) return;
    const key = input.value.trim();
    input.value = "";
    if (!/^[A-Za-z0-9_-]{16,256}$/.test(key)) {
      issue("Enter a valid API key for the selected provider.");
      input.focus();
      return;
    }
    if (!consent.checked) { issue("Confirm permission and enter your key again."); consent.focus(); return; }
    const attempt = beginQuickSetup();
    const current = () => !left && form.isConnected && location.hash === "#/setup" && attempt.current();
    if (!current()) return;
    for (const control of [input, consent, button, finish, ...choices]) control.disabled = true;
    button.textContent = "Connecting…";
    alert.hidden = list.hidden = true;
    list.textContent = "";
    try {
      const result = await globalThis.lantern!.configureQuickSetup!({ provider, key, consent: true }, { scope: attempt.scope, revision: attempt.revision, previous: attempt.previous });
      if (!current()) return;
      if (result.error) { issue(result.error); return; }
      if (!result.results?.length) throw new Error();
      const urls = result.results.flatMap(row => row.state === "ready" && row.url ? [row.url] : []);
      const ready = await installQuickSetupAddons(urls, current, attempt);
      if (!current()) return;
      if (ready.length) onManaged(ready);
      for (const provider of result.results) {
        const row = document.createElement("li");
        const installed = ready.some(addon => addon.transportUrl === provider.url);
        const name = provider.id === "torrentio" ? "Torrentio" : "AIOStreams";
        row.textContent = name + " — " + (installed ? "Connected" : provider.message ?? "Unavailable. Try again later.");
        row.className = installed ? "quick-ready" : "quick-unavailable";
        list.appendChild(row);
      }
      list.hidden = false;
      finish.disabled = !ready.length;
      if (!ready.length) issue("No providers connected. Try again or choose Advanced setup.");
      else { dismissGuidedSetup(); finish.focus(); }
    } catch {
      if (current()) issue("Setup could not finish. Check your connection and try again.");
    } finally {
      if (current()) {
        for (const control of [input, consent, button, ...choices]) control.disabled = false;
        button.textContent = "Connect & configure";
        if (finish.disabled && tv) button.focus();
      }
    }
  };
}

function renderAdvanced(host: HTMLElement, addons: Addon[], onInstalled: (addon: Addon) => void): void {
  const ready = steps.map((kind) => addons.some((addon) => !guidedAddonIssue(kind, addon)));
  host.innerHTML = `<div class="guided-setup">
    <header><h1 class="page-title">Set up Lantern</h1>
    <p>Connect two add-ons to start watching. Enter your key on ElfHosted and paste the install links here. Keep both private.</p></header>
    <div class="guided-steps">${steps.map((kind, i) => setupCard(kind, ready[i])).join("")}</div>
    <footer class="guided-actions">
      <a class="chip" href="#/addons">Other add-ons</a>
      <button type="button" class="chip" data-guided-later>Set up later</button>
      <button type="button" class="btn-primary" data-guided-finish ${ready.every(Boolean) ? "" : "disabled"}>Open Lantern</button>
    </footer>
  </div>`;
  for (const button of host.querySelectorAll<HTMLButtonElement>("[data-guided-finish], [data-guided-later]")) {
    button.onclick = () => {
      dismissGuidedSetup();
      navigate({ name: "home" });
    };
  }
  for (const form of host.querySelectorAll<HTMLFormElement>("[data-guided-form]")) {
    const kind = form.dataset.guidedForm as GuidedAddon;
    const input = form.querySelector<HTMLInputElement>("input")!;
    const button = form.querySelector<HTMLButtonElement>("button")!;
    const alert = form.querySelector<HTMLElement>("[role=alert]")!;
    form.onsubmit = async (event) => {
      event.preventDefault();
      const link = input.value.trim();
      if (button.disabled || !link) return;
      alert.hidden = true;
      button.disabled = true;
      button.textContent = "Connecting…";
      let issue: string | undefined;
      try {
        const addon = await addAddon(link, () => form.isConnected, (candidate) => {
          issue = guidedAddonIssue(kind, candidate);
          if (issue) throw new Error("Invalid guided setup link");
        });
        if (form.isConnected) {
          onInstalled(addon);
          const card = form.closest(".guided-card");
          if (card) card.outerHTML = setupCard(kind, true);
          const finish = host.querySelector<HTMLButtonElement>("[data-guided-finish]");
          if (finish) finish.disabled = host.querySelectorAll("[data-guided-ready]").length !== steps.length;
        }
      } catch {
        if (!form.isConnected) return;
        alert.textContent = issue ?? "Unable to load that add-on. Check the install link and try again.";
        alert.hidden = false;
        button.disabled = false;
        button.textContent = "Connect";
      }
    };
  }
}
