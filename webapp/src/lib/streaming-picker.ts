import { escapeHtml } from "./dom";
import { featuredServiceIds, type StreamingService } from "./streaming-catalogs";
import { enhanceTvCatalogSelect } from "./tvCatalogPicker";

export function servicePicker(services: StreamingService[], label: string, includeAll = false): string {
  const all = { id: "", name: "All services" };
  const list = includeAll ? [all, ...services] : services;
  const featured = services.filter((service) => featuredServiceIds.includes(service.id));
  const buttons = includeAll ? [all, ...featured.slice(0, 5)] : featured;
  return `<div class="streaming-service-picker" role="group" aria-label="${escapeHtml(label)}">
    ${buttons.map((service) =>
      `<button type="button" class="chip" data-streaming-service="${escapeHtml(service.id)}" aria-pressed="false">${escapeHtml(service.name)}</button>`).join("")}
    <label class="streaming-service-select">${includeAll ? "Streaming service" : "All services"}
      <select data-service-select aria-label="${escapeHtml(label)}">
        ${list.map((service) =>
          `<option value="${escapeHtml(service.id)}">${escapeHtml(service.name)}</option>`).join("")}
      </select>
    </label>
  </div>`;
}

export function wireServicePicker(section: HTMLElement, initial: string, onSelect: (id: string) => void): void {
  const picker = section.querySelector<HTMLSelectElement>("[data-service-select]");
  if (!picker) return;
  const refreshTvSelection = enhanceTvCatalogSelect(picker, "Streaming service", section.id + "-service-tv");
  const buttons = Array.from(section.querySelectorAll<HTMLButtonElement>("[data-streaming-service]"));
  function select(id: string) {
    if (!picker || !Array.from(picker.options).some((option) => option.value === id)) return;
    picker.value = id;
    refreshTvSelection?.();
    for (const button of buttons) {
      const selected = button.dataset.streamingService === id;
      button.classList.toggle("selected", selected);
      button.setAttribute("aria-pressed", String(selected));
    }
    onSelect(id);
  }
  for (const button of buttons) {
    const id = button.dataset.streamingService ?? "";
    if (refreshTvSelection) button.dataset.tvKey = `${section.id}-service-${id || "all"}`;
    button.onclick = () => select(id);
  }
  picker.onchange = () => select(picker.value);
  select(initial);
}
