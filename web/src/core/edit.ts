// Pure editing helpers for the composer: removing a flagged item from a field,
// and marking which words of the note made it into the alert (Proof beat).
import { canonicalGroups, canonicalize, isNotStatedValue } from "./check";
import { NOT_STATED } from "./format";

function containsTokens(haystack: string[], needle: string[]): boolean {
  for (let i = 0; i + needle.length <= haystack.length; i++) {
    if (needle.every((t, j) => haystack[i + j] === t)) return true;
  }
  return false;
}

const NUMBER_TOKEN = /^[0-9]+(?:[.:][0-9]+)*$/;
const UNIT_WORDS = new Set(["mmhg", "mg/dl", "mg", "%", "bpm", "min", "mins", "minutes", "kg", "mmol/l"]);

function wordHasNumber(word: string): boolean {
  return canonicalize(word).some((t) => NUMBER_TOKEN.test(t));
}

/**
 * Inside an item that holds other numbers ("GCS 14 temp 101"), removes only the flagged
 * number with its label words before it and a unit after it. Returns null if not applicable.
 */
function removeNumberPair(item: string, flagged: string[]): string | null {
  const words = item.split(/\s+/).filter((w) => w.length > 0);
  const at = words.findIndex((w) => containsTokens(canonicalize(w), flagged));
  if (at < 0) return null;
  const otherNumbers = words.filter((w, i) => i !== at && wordHasNumber(w)).length;
  if (otherNumbers === 0) return null;
  let start = at;
  while (start > 0 && !wordHasNumber(words[start - 1]) && !/[,;]$/.test(words[start - 1])) start -= 1;
  let end = at + 1;
  if (end < words.length && UNIT_WORDS.has(words[end].toLowerCase().replace(/[,;.]$/, ""))) end += 1;
  return [...words.slice(0, start), ...words.slice(end)].join(" ").replace(/[\s,;]+$/, "").trim();
}

/**
 * Removes the flagged text from a field. If its list item (split on ";" then ",") holds other
 * numbers, only the flagged number and its label go ("GCS 14 temp 101" keeps "GCS 14");
 * otherwise the whole item goes. An emptied field reads "not stated". Vectors: shared/edit-tests.json.
 */
export function removeFlagged(value: string, flaggedText: string): string {
  const needle = canonicalize(flaggedText);
  const isNumber = needle.length === 1 && NUMBER_TOKEN.test(needle[0]);
  const separator = value.includes(";") ? ";" : ",";
  const kept: string[] = [];
  for (const raw of value.split(separator)) {
    const item = raw.trim();
    if (item.length === 0) continue;
    if (!containsTokens(canonicalize(item), needle)) {
      kept.push(item);
      continue;
    }
    const narrowed = isNumber ? removeNumberPair(item, needle) : null;
    if (narrowed) kept.push(narrowed);
  }
  const joined = kept.join(separator === ";" ? "; " : ", ").trim();
  return joined.length === 0 || isNotStatedValue(joined) ? NOT_STATED : joined;
}

export interface NoteWord {
  text: string;
  used: boolean;
}

/**
 * Splits the note into words and spaces, marking words that belong to a canonical
 * group appearing in the alert. Groups span multi-word synonyms ("pulse ox").
 */
export function markUsedWords(note: string, usedTokens: Set<string>): NoteWord[] {
  const usedRanges = canonicalGroups(note)
    .filter((g) => g.canonical.some((t) => usedTokens.has(t)))
    .map((g) => [g.start, g.end] as const);
  const isUsed = (start: number, end: number) => usedRanges.some(([s, e]) => start < e && end > s);
  const words: NoteWord[] = [];
  let offset = 0;
  for (const part of note.split(/(\s+)/)) {
    if (part.length > 0) words.push({ text: part, used: !/^\s+$/.test(part) && isUsed(offset, offset + part.length) });
    offset += part.length;
  }
  return words;
}
