// The alert in the fixed field order, shared by the board and the composer preview.
import { FIELDS, NOT_STATED, type AlertFields } from "../core/format";
import { changedFields, etaChange, vitalChanges } from "../core/update";
import { modelLabel, type Platform } from "../core/trace";
import type { AlertSource } from "../services/alerts";
import { h } from "./dom";

/** "On device, Apple", "On device, Gemini Nano", "Cloud, Gemini" or "Typed by medic", from the source the SDK reported. */
export function sourceBadge(source: AlertSource, platform: Platform): HTMLElement {
  return h("span", { class: `badge badge-${source}` }, modelLabel(source, platform));
}

/** The measured trace line under the badge, stored with the alert. */
export function traceLine(trace: string | undefined): HTMLElement | null {
  return trace ? h("p", { class: "trace" }, trace) : null;
}

/** On the board, the trace line only where the cloud really rewrote the draft. */
export function boardTraceLine(trace: string | undefined): HTMLElement | null {
  return trace && /\bCloud\b/.test(trace) ? traceLine(trace) : null;
}

/** What the card shows changed: the version before the latest update, and that update's number. */
export interface Change {
  before: AlertFields;
  number: number;
}

/**
 * Read-only list of fields. Unstated fields are shown, muted, so the receiving hospital sees what is missing.
 * After an update, a changed field carries "Update N", and a vital sign whose label had another value reads
 * "GCS 14 → 11". No word and no colour for the direction of a change.
 */
export function fieldList(fields: AlertFields, change?: Change): HTMLElement {
  const changed = new Set(change ? changedFields(change.before, fields) : []);
  return h(
    "dl",
    { class: "fields" },
    ...FIELDS.flatMap((f) => {
      const value = fields[f.key];
      const unstated = value === NOT_STATED;
      const tag = change && changed.has(f.key) ? h("span", { class: "changed-tag" }, ` · Update ${change.number}`) : null;
      let shown: string = unstated ? "Not stated" : value;
      if (change && f.key === "vitalSigns" && !unstated) {
        shown = vitalChanges(change.before.vitalSigns, value).map((i) => i.text).join("; ");
      }
      if (change && f.key === "eta" && !unstated) shown = etaChange(change.before.eta, value) ?? value;
      return [h("dt", {}, f.label, tag), h("dd", { class: unstated ? "unstated" : undefined }, shown)];
    }),
  );
}
