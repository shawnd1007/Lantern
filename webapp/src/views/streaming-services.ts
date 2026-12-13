import { escapeHtml } from "../lib/dom";
import { mediaLabels, onDemandTypes, streamingCatalogServices, type OnDemandType } from "../lib/genre-catalogs";
import { hashFor } from "../lib/router";
import type { Addon } from "../lib/types";

// JustWatch provider icon IDs. The plain service name is also shown for providers without an icon.
const providerIcons: Record<string, number> = {
  abc: 5983493, act: 151881328, al4: 306402519, amp: 322992749, atp: 357333613,
  bbc: 694553, bbo: 340824362, clv: 9899714, cpd: 176922513, crc: 308609719, cru: 324213205,
  cts: 48600036, dnp: 313118777, dpe: 241126382, gop: 270278212, hay: 301318462, hbm: 332884837,
  hlu: 116305230, iqi: 313528607, itv: 302120301, jhs: 326071631, mbi: 164970114, mgl: 243233518,
  mp9: 321303679, nbc: 922526, nfk: 14385750, nfx: 207360008, nlz: 208142146, pbs: 78090545,
  pcp: 194173870, pmp: 242706661, sha: 280600874, shd: 2562359, sst: 330520548, stz: 301254735,
  vik: 149297567, vil: 302491363, zee: 331880023,
};

export function renderStreamingServices(host: HTMLElement, addons: Addon[], type: OnDemandType): void {
  const keepFocus = document.activeElement instanceof HTMLElement && document.activeElement.matches("[data-directory-type]");
  const services = streamingCatalogServices(addons).filter((service) => service.catalogs.some((ref) => ref.def.type === type));
  host.innerHTML = `<section class="discover streaming-directory" aria-labelledby="streaming-directory-title">
    <header class="discover-head catalog-heading">
      <h1 class="page-title" id="streaming-directory-title">Streaming Services</h1>
      <nav class="catalog-view-switch" aria-label="Streaming catalog type">
        ${onDemandTypes.map((entry) => `<a data-directory-type href="${hashFor({ name: "services", type: entry })}"${entry === type ? ' aria-current="page"' : ""}>${mediaLabels[entry]}</a>`).join("")}
      </nav>
    </header>
    <div class="streaming-directory-grid" role="group" aria-label="${mediaLabels[type]} by streaming service">
      ${services.map(({ id, name }) => {
        const href = escapeHtml(hashFor({ name: "catalog", service: id, type, fromServices: type }));
        const logo = providerIcons[id];
        return `<a class="streaming-directory-card" href="${href}">
          <span class="streaming-directory-logo" aria-hidden="true">
            ${escapeHtml(name.slice(0, 1))}
            ${logo ? `<img src="https://images.justwatch.com/icon/${logo}/s100/img" alt="" loading="lazy" referrerpolicy="no-referrer">` : ""}
          </span>
          <span class="streaming-directory-name">${escapeHtml(name)}</span>
        </a>`;
      }).join("")}
    </div>
  </section>`;
  for (const img of host.querySelectorAll<HTMLImageElement>(".streaming-directory-logo img")) {
    img.addEventListener("error", () => img.remove(), { once: true });
  }
  window.scrollTo(0, 0);
  if (keepFocus) host.querySelector<HTMLElement>('[data-directory-type][aria-current="page"]')?.focus();
}
