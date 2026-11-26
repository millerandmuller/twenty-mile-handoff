// Parses the model's labelled lines ("VITAL SIGNS: ...") into alert fields.
// Plan B from the brief: iOS has no documented structured output for hybrid yet,
// so both clients use the same labelled-line prompt and the same parser rules.
import { FIELDS, NOT_STATED, emptyFields, type AlertFields, type FieldKey } from "./format";
import { canonicalize, isNotStatedValue } from "./check";

const LABEL_TO_KEY: ReadonlyMap<string, FieldKey> = new Map(
  FIELDS.map((f) => [f.label.toUpperCase(), f.key]),
);

/** Strips list markers and markdown emphasis the model may add around a line. */
function cleanLine(line: string): string {
  return line
    .replace(/\uFF1A/g, ":") // fullwidth colon
    .replace(/^[\s>*\-•]+/, "")
    .replace(/^\d+[.)]\s*/, "") // "1. ETA:" or "2) ALERT:"
    .replace(/\*\*|__/g, "")
    .trim();
}

function splitLabel(line: string): { label: string; value: string } | null {
  const colon = line.indexOf(":");
  if (colon <= 0) return null;
  return {
    label: line.slice(0, colon).trim().replace(/\s+/g, " ").toUpperCase(),
    value: line.slice(colon + 1).trim(),
  };
}

/** A list item that says nothing: "not stated", or a label followed by it ("last known well not stated"). */
function saysNothing(item: string): boolean {
  if (isNotStatedValue(item)) return true;
  const tokens = canonicalize(item);
  return tokens.length >= 2 && tokens[tokens.length - 2] === "not" && tokens[tokens.length - 1] === "stated";
}

interface FieldItems {
  separator: ";" | ",";
  items: string[];
}

function splitItems(value: string): FieldItems {
  const separator = value.includes(";") ? ";" : ",";
  return { separator, items: value.split(separator).map((i) => i.trim()).filter((i) => i.length > 0) };
}

function joinItems(f: FieldItems): string {
  return f.items.length === 0 ? NOT_STATED : f.items.join(f.separator === ";" ? "; " : ", ");
}

const itemKey = (item: string) => canonicalize(item).join(" ");

/** The ETA, the alert type and the chief complaint are never removed as repeats: they anchor the card. */
const KEEP_WHOLE: ReadonlySet<FieldKey> = new Set<FieldKey>(["eta", "alert", "chiefComplaint"]);

/**
 * Cleans what small on-device models do: drops items that say nothing, and keeps a fact repeated
 * in two fields only in the later one (in protocol order that is its proper home, e.g. vitals
 * copied into Present condition stay in Vital signs). The chief complaint is the exception: it
 * keeps its items, and Present condition drops what only repeats it. Only removes; never adds or rewords.
 */
function tidy(raw: Map<FieldKey, string>): AlertFields {
  const fields = emptyFields();
  const split = new Map<FieldKey, FieldItems>();
  for (const f of FIELDS) {
    const value = raw.get(f.key);
    if (value === undefined) continue;
    const parts = splitItems(value);
    split.set(f.key, { ...parts, items: parts.items.filter((i) => !saysNothing(i)) });
  }
  FIELDS.forEach((f, index) => {
    const own = split.get(f.key);
    if (!own) return;
    if (KEEP_WHOLE.has(f.key)) {
      fields[f.key] = joinItems(own);
      return;
    }
    const later = new Set<string>();
    const others = FIELDS.slice(index + 1);
    if (f.key === "presentCondition") others.push(...FIELDS.filter((g) => g.key === "chiefComplaint"));
    for (const g of others) {
      for (const item of split.get(g.key)?.items ?? []) {
        later.add(itemKey(item));
        for (const sub of item.split(",")) later.add(itemKey(sub));
      }
    }
    // An item goes when it, or every comma part of it, is repeated in a later field.
    const repeated = (item: string) =>
      later.has(itemKey(item)) || item.split(",").every((sub) => sub.trim() === "" || later.has(itemKey(sub)));
    const kept = own.items.filter((item) => !repeated(item));
    fields[f.key] = joinItems({ ...own, items: kept.length === own.items.length ? own.items : kept });
  });
  return fields;
}

export function parseAlertOutput(output: string): AlertFields {
  const raw = new Map<FieldKey, string>();
  for (const line of output.split(/\r?\n/)) {
    const parts = splitLabel(cleanLine(line));
    if (!parts) continue;
    const key = LABEL_TO_KEY.get(parts.label);
    if (!key || raw.has(key)) continue; // first value wins
    raw.set(key, parts.value);
  }
  return tidy(raw);
}
