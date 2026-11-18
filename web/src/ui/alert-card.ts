// The alert in the fixed field order, shared by the board and the composer preview.
import { FIELDS, NOT_STATED, type AlertFields } from "../core/format";
import type { AlertSource } from "../services/alerts";
import { h } from "./dom";

const SOURCE_LABEL: Record<AlertSource, string> = {
  on_device: "On device",
  in_cloud: "Cloud",
  manual: "Typed by medic",
};

export function sourceBadge(source: AlertSource): HTMLElement {
  return h("span", { class: `badge badge-${source}` }, SOURCE_LABEL[source]);
}

/** Read-only list of fields. Unstated fields are shown, muted, so the nurse sees what is missing. */
export function fieldList(fields: AlertFields): HTMLElement {
  return h(
    "dl",
    { class: "fields" },
    ...FIELDS.flatMap((f) => {
      const value = fields[f.key];
      const unstated = value === NOT_STATED;
      return [
        h("dt", {}, f.label),
        h("dd", { class: unstated ? "unstated" : undefined }, unstated ? "Not stated" : value),
      ];
    }),
  );
}
