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

/**
 * Removes the list item (split on ";" then ",") that holds the flagged text.
 * "SBP 210; pulse 58" without "210" becomes "pulse 58". An emptied field reads "not stated".
 */
export function removeFlagged(value: string, flaggedText: string): string {
  const needle = canonicalize(flaggedText);
  const separator = value.includes(";") ? ";" : ",";
  const kept = value
    .split(separator)
    .map((s) => s.trim())
    .filter((s) => s.length > 0 && !containsTokens(canonicalize(s), needle));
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
