import type { Addon } from "../lib/types";
import { addAddon, installQuickSetupAddons } from "../lib/store";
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

const providerNames = { torrentio: "Torrentio", aiostreams: "AIOStreams" };

function renderQuickSetup(host: HTMLElement, onManagedInstalled: (addons: Addon[]) => void): void {
  host.innerHTML = `<div class="guided-setup quick-setup">
    <header><h1 class="page-title">Welcome to Lantern</h1>
    <p>Connect Real-Debrid. Lantern takes care of configuring your playback sources.</p></header>
    <section class="guided-card">
      <h2>Real-Debrid</h2>
      <p>Find your personal key on <a href="https://real-debrid.com/apitoken" target="_blank" rel="noopener noreferrer">real-debrid.com/apitoken</a>.</p>
      <form data-quick-setup>
        <label for="quick-key">API key</label>
        <input class="search-input" id="quick-key" type="password" autocomplete="off" spellcheck="false" required placeholder="Paste your API key" />
        <label class="quick-consent"><input type="checkbox" required data-quick-consent />
          Allow Lantern to send this key to Real-Debrid, Torrentio and ElfHosted AIOStreams to configure my account. Use only sources I have permission to access.</label>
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
  const leave = () => { input.value = ""; dismissGuidedSetup(); navigate({ name: "home" }); };
  finish.onclick = leave;
  later.onclick = leave;
  advanced.onclick = () => { input.value = ""; navigate({ name: "addons" }); };
  form.onsubmit = async event => {
    event.preventDefault();
    const key = input.value.trim();
    if (!key || !consent.checked || button.disabled) return;
    input.value = "";
    for (const control of [input, consent, button, finish, advanced, later]) control.disabled = true;
    button.textContent = "Connecting…";
    alert.hidden = true;
    list.hidden = true;
    list.replaceChildren();
    try {
      const result = await globalThis.lantern!.configureQuickSetup!({ key, consent: true });
      if (!form.isConnected) return;
      if (result.error) { alert.textContent = result.error; alert.hidden = false; return; }
      const ready = await installQuickSetupAddons((result.results ?? []).flatMap(r => r.state === "ready" && r.url ? [r.url] : []),
        () => form.isConnected);
      if (!form.isConnected) return;
      onManagedInstalled(ready);
      for (const provider of result.results ?? []) {
        const row = document.createElement("li");
        const installed = ready.some(addon => addon.transportUrl === provider.url);
        row.textContent = providerNames[provider.id] + ": " +
          (installed ? "Connected" : provider.message ?? "Could not load the manifest. Try again.");
        row.className = installed ? "quick-ready" : "quick-unavailable";
        list.append(row);
      }
      list.hidden = false;
      finish.disabled = !ready.length;
      if (!ready.length) {
        alert.textContent = "No playback providers could be connected. Retry or use Advanced setup.";
        alert.hidden = false;
      }
    } catch {
      if (!form.isConnected) return;
      // Never render a transport exception: it can include a credential-bearing URL.
      alert.textContent = "Setup could not finish. Check your key, subscription and network connection.";
      alert.hidden = false;
    } finally {
      if (form.isConnected) {
        for (const control of [input, consent, button, advanced, later]) control.disabled = false;
        button.textContent = "Connect & configure";
      }
    }
  };
}

export function renderGuidedSetup(host: HTMLElement, addons: Addon[], onInstalled: (addon: Addon) => void,
  onManagedInstalled?: (addons: Addon[]) => void): void {
  if (globalThis.lantern?.platform === "macos" && globalThis.lantern.configureQuickSetup) {
    renderQuickSetup(host, onManagedInstalled ?? (ready => ready.forEach(onInstalled)));
    return;
  }
  renderLegacySetup(host, addons, onInstalled);
}

function renderLegacySetup(host: HTMLElement, addons: Addon[], onInstalled: (addon: Addon) => void): void {
  const ready = steps.map((kind) => addons.some((addon) => !guidedAddonIssue(kind, addon)));
  host.innerHTML = `<div class="guided-setup">
    <header><h1 class="page-title">Set up Lantern</h1>
    <p>Connect two add-ons to start watching. Enter your key on ElfHosted and paste the install links here. Keep both private.</p></header>
    <div class="guided-steps">${steps.map((kind, i) => setupCard(kind, ready[i])).join("")}</div>
    <footer class="guided-actions">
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
