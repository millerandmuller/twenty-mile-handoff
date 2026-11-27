// An update after the first alert: she says only what changed, the model writes it into the same
// ten lines, and this code merges it into the alert and computes what changed. Pure; mirrored in
// ios/HandoffCore/Sources/HandoffCore/Update.swift. Vectors: shared/update-tests.json.
import { canonicalize, checkAlert, checkMissing, isNotStatedValue, sourceText, vitalLabel, type Flag } from "./check";
import { FIELDS, NOT_STATED, type AlertFields, type FieldKey } from "./format";

/** Fields where a new value replaces the old one: the arrival time and the change en route. */
const REPLACED: ReadonlySet<FieldKey> = new Set<FieldKey>(["eta", "trend"]);

interface Items {
  separator: string;
  items: string[];
}

function split(value: string): Items {
  if (isNotStatedValue(value)) return { separator: "; ", items: [] };
  const separator = value.includes(";") || !value.includes(",") ? ";" : ",";
  return {
    separator: `${separator} `,
    items: value.split(separator).map((i) => i.trim()).filter((i) => i.length > 0),
  };
}

const key = (item: string) => canonicalize(item).join(" ");

/**
 * The alert after the update. The alert type stays. ETA and Trend: a stated value replaces the old one.
 * Vital signs: by label, a new GCS replaces the GCS; a vital sign she did not mention stays; a new one is added.
 * Every other field: her new items are added after the old ones. A field the update leaves unstated stays.
 */
export function mergeUpdate(base: AlertFields, update: AlertFields): AlertFields {
  const merged = { ...base };
  for (const f of FIELDS) {
    const before = base[f.key];
    const after = update[f.key];
    if (f.key === "alert" || isNotStatedValue(after)) continue;
    if (REPLACED.has(f.key) || isNotStatedValue(before)) {
      merged[f.key] = after;
      continue;
    }
    const old = split(before);
    const items = [...old.items];
    for (const item of split(after).items) {
      const label: string | null = f.key === "vitalSigns" ? vitalLabel(item) : null;
      const at = label ? items.findIndex((i) => vitalLabel(i) === label) : -1;
      if (at >= 0) items[at] = item;
      else if (!items.some((i) => key(i) === key(item))) items.push(item);
    }
    merged[f.key] = items.length === 0 ? NOT_STATED : items.join(f.key === "vitalSigns" ? old.separator : "; ");
  }
  return merged;
}

export interface ShownItem {
  text: string;
  changed: boolean;
}

/**
 * Vital signs as the board shows them after an update: an item whose label had another value before
 * reads "GCS 14 → 11" (the old item, then the new one from its first number that starts a word). No arrow without the
 * same label on both sides.
 */
export function vitalChanges(before: string, after: string): ShownItem[] {
  const old = split(before).items;
  return split(after).items.map((item) => {
    const label = vitalLabel(item);
    const previous = label ? old.find((i) => vitalLabel(i) === label) : undefined;
    if (!previous || key(previous) === key(item)) return { text: item, changed: false };
    // The new value from its first number that starts a word ("SpO2 93%" gives "93%").
    const at = item.search(/(?<![A-Za-z0-9])[0-9]/);
    return { text: `${previous} → ${at > 0 ? item.slice(at) : item}`, changed: true };
  });
}

/** A changed ETA as the board and the phone show it, "35 min → 15 min"; null if it did not change. */
export function etaChange(before: string, after: string): string | null {
  if (isNotStatedValue(before) || isNotStatedValue(after) || key(before) === key(after)) return null;
  return `${before} → ${after}`;
}

/** The fields whose value differs between two versions of the alert. */
export function changedFields(before: AlertFields, after: AlertFields): FieldKey[] {
  return FIELDS.filter((f) => key(before[f.key]) !== key(after[f.key])).map((f) => f.key);
}

/**
 * The check for an update, against both of her notes together: nothing in the merged alert that is in
 * none of her notes, and nothing from the update note missing from the merged alert.
 */
export function checkUpdate(merged: AlertFields, alertTypeLabel: string, earlierNotes: string[], updateNote: string): Flag[] {
  const allNotes = [...earlierNotes, updateNote].join("\n");
  return [...checkAlert(merged, sourceText(alertTypeLabel, allNotes)), ...checkMissing(merged, updateNote)];
}
