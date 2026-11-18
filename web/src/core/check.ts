// The check "only what she said": every number and listed term in the alert
// must appear in the medic's own input (alert type + note), after both are
// normalized with the shared synonyms. Rules: shared/check-rules.json.
import rulesJson from "../../../shared/check-rules.json";
import { FIELDS, type AlertFields, type FieldKey } from "./format";

export type FlagKind = "number" | "term";

export interface Flag {
  field: FieldKey;
  kind: FlagKind;
  text: string;
}

interface Phrase {
  tokens: string[];
  canonical: string[];
}

const NUMBER = /^[0-9]+(?:[.:][0-9]+)*$/;
const TOKEN = /[0-9]+(?:[.:][0-9]+)*|[a-z0-9]+/g;

/** NFKC folds fullwidth digits and letters to ASCII on both platforms, then lowercases. */
function fold(text: string): string {
  return text.normalize("NFKC").toLowerCase();
}

export function tokenize(text: string): string[] {
  return fold(text).match(TOKEN) ?? [];
}

interface Token {
  text: string;
  start: number;
  end: number;
}

function tokenizeWithOffsets(text: string): Token[] {
  return [...fold(text).matchAll(TOKEN)].map((m) => ({
    text: m[0],
    start: m.index ?? 0,
    end: (m.index ?? 0) + m[0].length,
  }));
}

/** A run of original characters and the canonical tokens it became. */
export interface CanonicalGroup {
  start: number;
  end: number;
  canonical: string[];
}

/** Synonym phrases, longest first, each mapping to its canonical tokens. */
function buildPhrases(synonyms: Record<string, string[]>): Phrase[] {
  const phrases: Phrase[] = [];
  for (const [canonical, variants] of Object.entries(synonyms)) {
    const canonTokens = tokenize(canonical);
    for (const v of [canonical, ...variants]) {
      const tokens = tokenize(v);
      if (tokens.length > 0) phrases.push({ tokens, canonical: canonTokens });
    }
  }
  return phrases.sort((a, b) => b.tokens.length - a.tokens.length);
}

const PHRASES = buildPhrases(rulesJson.synonyms);
const TERMS: string[][] = rulesJson.terms
  .map(tokenize)
  .filter((t) => t.length > 0)
  .sort((a, b) => b.length - a.length);
const NOT_STATED_VALUES = new Set(rulesJson.notStatedValues.map((v) => v.trim().toLowerCase()));

export function isNotStatedValue(value: string): boolean {
  return NOT_STATED_VALUES.has(value.trim().toLowerCase());
}

function matchesAt(tokens: string[], at: number, phrase: string[]): boolean {
  if (at + phrase.length > tokens.length) return false;
  return phrase.every((t, i) => tokens[at + i] === t);
}

/** One left-to-right pass; the longest synonym wins, consumed tokens are not re-matched. */
export function canonicalGroups(text: string): CanonicalGroup[] {
  const tokens = tokenizeWithOffsets(text);
  const words = tokens.map((t) => t.text);
  const groups: CanonicalGroup[] = [];
  let i = 0;
  while (i < tokens.length) {
    const hit = PHRASES.find((p) => matchesAt(words, i, p.tokens));
    const length = hit ? hit.tokens.length : 1;
    groups.push({
      start: tokens[i].start,
      end: tokens[i + length - 1].end,
      canonical: hit ? hit.canonical : [words[i]],
    });
    i += length;
  }
  return groups;
}

export function canonicalize(text: string): string[] {
  return canonicalGroups(text).flatMap((g) => g.canonical);
}

function containsSequence(haystack: string[], needle: string[]): boolean {
  for (let i = 0; i + needle.length <= haystack.length; i++) {
    if (matchesAt(haystack, i, needle)) return true;
  }
  return false;
}

/** The medic's own input: the alert type she picked plus what she said or typed. */
export function sourceText(alertTypeLabel: string, note: string): string {
  return `${alertTypeLabel}. ${note}`;
}

function checkField(field: FieldKey, value: string, source: string[], sourceNumbers: Set<string>): Flag[] {
  if (isNotStatedValue(value)) return [];
  const tokens = canonicalize(value);
  const flags: Flag[] = [];
  const seen = new Set<string>();
  const add = (kind: FlagKind, text: string) => {
    const id = `${kind}:${text}`;
    if (seen.has(id)) return;
    seen.add(id);
    flags.push({ field, kind, text });
  };
  let i = 0;
  while (i < tokens.length) {
    if (NUMBER.test(tokens[i])) {
      if (!sourceNumbers.has(tokens[i])) add("number", tokens[i]);
      i += 1;
      continue;
    }
    const term = TERMS.find((t) => matchesAt(tokens, i, t));
    if (term) {
      if (!containsSequence(source, term)) add("term", term.join(" "));
      i += term.length;
      continue;
    }
    i += 1;
  }
  return flags;
}

export function checkAlert(fields: AlertFields, source: string): Flag[] {
  const sourceTokens = canonicalize(source);
  const sourceNumbers = new Set(sourceTokens.filter((t) => NUMBER.test(t)));
  return FIELDS.flatMap((f) => checkField(f.key, fields[f.key], sourceTokens, sourceNumbers));
}

/**
 * Canonical tokens of the alert that matched the source, used to highlight
 * in the medic's note which of her words ended up in the alert.
 */
export function usedSourceTokens(fields: AlertFields): Set<string> {
  const used = new Set<string>();
  for (const f of FIELDS) {
    if (isNotStatedValue(fields[f.key])) continue;
    for (const t of canonicalize(fields[f.key])) used.add(t);
  }
  return used;
}
