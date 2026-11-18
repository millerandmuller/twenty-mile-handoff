// Parses the model's labelled lines ("VITAL SIGNS: ...") into alert fields.
// Plan B from the brief: iOS has no documented structured output for hybrid yet,
// so both clients use the same labelled-line prompt and the same parser rules.
import { FIELDS, NOT_STATED, emptyFields, type AlertFields, type FieldKey } from "./format";
import { isNotStatedValue } from "./check";

const LABEL_TO_KEY: ReadonlyMap<string, FieldKey> = new Map(
  FIELDS.map((f) => [f.label.toUpperCase(), f.key]),
);

/** Strips list markers and markdown emphasis the model may add around a line. */
function cleanLine(line: string): string {
  return line.replace(/^[\s>*\-•]+/, "").replace(/\*\*|__/g, "").trim();
}

function splitLabel(line: string): { label: string; value: string } | null {
  const colon = line.indexOf(":");
  if (colon <= 0) return null;
  return {
    label: line.slice(0, colon).trim().replace(/\s+/g, " ").toUpperCase(),
    value: line.slice(colon + 1).trim(),
  };
}

/**
 * Drops "not stated" list items the model appends to a field that has a value
 * ("LKW 14:10; not stated" becomes "LKW 14:10"). Untouched if nothing is dropped.
 */
function dropNotStatedItems(value: string): string {
  if (isNotStatedValue(value)) return NOT_STATED;
  const separator = value.includes(";") ? ";" : ",";
  const items = value.split(separator);
  const kept = items.filter((item) => !isNotStatedValue(item));
  if (kept.length === items.length) return value;
  if (kept.length === 0) return NOT_STATED;
  return kept.map((item) => item.trim()).join(separator === ";" ? "; " : ", ");
}

export function parseAlertOutput(output: string): AlertFields {
  const fields = emptyFields();
  const seen = new Set<FieldKey>();
  for (const raw of output.split(/\r?\n/)) {
    const parts = splitLabel(cleanLine(raw));
    if (!parts) continue;
    const key = LABEL_TO_KEY.get(parts.label);
    if (!key || seen.has(key)) continue; // first value wins
    seen.add(key);
    fields[key] = dropNotStatedItems(parts.value);
  }
  return fields;
}
