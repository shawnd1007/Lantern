import type { Addon } from "../lib/types";
import { addAddon } from "../lib/store";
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
  const tv = document.documentElement.classList.contains("lantern-android-tv");
  const tvInstructions = kind === "metadata"
    ? "Choose your catalogs, save the setup, and copy the install link."
    : "Enable your playback service and a source, then save and copy the manifest URL.";
  return `<section class="guided-card" aria-labelledby="guided-${kind}">
    <h2 id="guided-${kind}">${option.name}</h2>
    ${tv ? "" : `<p>${kind === "metadata" ? "Catalogs, posters, descriptions, and episode details." :
      "Playback sources from one add-on connected to your debrid service."}</p>`}
    ${ready ? `<p class="watched-badge" data-guided-ready="${kind}">${icon("check")}<span>Connected</span></p>` : `
      ${tv ? `<div class="guided-tv-link"><img data-guided-qr="${kind}" width="106" height="106"
        alt="QR code for ${option.name} setup" hidden /><div><strong>Open on your phone</strong>
        <p>${tvInstructions}</p><span>${option.configureUrl}</span></div></div>` :
        `${setupInstructions(kind)}<a class="chip" href="${option.configureUrl}" target="_blank" rel="noopener noreferrer">Open ${option.name} on ElfHosted</a>`}
      <form data-guided-form="${kind}">
        <label for="guided-${kind}-url">${option.name} install link</label>
        <div class="guided-input"><input class="search-input" id="guided-${kind}-url" type="password" inputmode="url"
            autocomplete="off" spellcheck="false" required placeholder="Paste the generated link" />
          <button class="chip" type="submit">Connect</button></div>
        <p class="addon-error" role="alert" hidden></p>
      </form>`}
  </section>`;
}

export function renderGuidedSetup(host: HTMLElement, addons: Addon[], onInstalled: (addon: Addon) => void): void {
  const ready = steps.map((kind) => addons.some((addon) => !guidedAddonIssue(kind, addon)));
  const tv = document.documentElement.classList.contains("lantern-android-tv");
  host.innerHTML = `<div class="guided-setup">
    <header><h1 class="page-title">Set up Lantern</h1>
    <p>${tv ? "Scan both codes on your phone, then enter your install links here." :
      "Connect two add-ons to start watching. Enter your key on ElfHosted and paste the install links here. Keep both private."}</p></header>
    <div class="guided-steps">${steps.map((kind, i) => setupCard(kind, ready[i])).join("")}</div>
    <footer class="guided-actions">
      <button type="button" class="chip" data-guided-later>Set up later</button>
      <button type="button" class="btn-primary" data-guided-finish ${ready.every(Boolean) ? "" : "disabled"}>Open Lantern</button>
    </footer>
  </div>`;
  const codes = host.querySelectorAll<HTMLImageElement>("[data-guided-qr]");
  if (codes.length) void import("qrcode").then(async ({ toDataURL }) => {
    await Promise.all(Array.from(codes, async (code) => {
      const kind = code.dataset.guidedQr as GuidedAddon;
      code.src = await toDataURL(guidedOptions[kind].configureUrl, { width: 260, margin: 4 });
      code.hidden = false;
    }));
  }).catch(() => {});
  for (const button of host.querySelectorAll<HTMLButtonElement>("[data-guided-finish], [data-guided-later]")) {
    button.onclick = () => {
      dismissGuidedSetup();
      window.scrollTo(0, 0);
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
