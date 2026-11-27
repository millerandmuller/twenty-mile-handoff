// The check, in two directions. Rules: shared/check-rules.json.
// "Only what she said": every number and listed term in the alert must appear in the medic's
// own input (alert type + note); a negation must stand next to the same word as in her note;
// a field must not hold label words alone; vital signs sit in Vital signs, each with its label.
// "Everything she said": every number and listed term in her note must appear in the alert.
// Both texts are normalized with the shared synonyms first.
import rulesJson from "../../../shared/check-rules.json";
import { FIELDS, type AlertFields, type FieldKey } from "./format";

export type FlagKind = "number" | "term" | "label" | "place" | "unlabelled" | "missing";

/** `field` is "note" for a value she said that is missing from the alert. */
export interface Flag {
  field: FieldKey | "note";
  kind: FlagKind;
  text: string;
}

export const flagId = (f: Flag): string => `${f.field}:${f.kind}:${f.text}`;

export interface FlagMessage {
  title: string;
  detail: string;
  confirm: string;
  remove: boolean;
}

/**
 * The words shown for a flag; the same on both clients. With the field's value, a flagged term is quoted as it
 * stands in the alert ("12-lead", not the normalized "ecg"), so she sees which word is meant.
 */
export function flagMessage(flag: Flag, fieldLabel: string, fieldValue?: string): FlagMessage {
  const m = rulesJson.messages[flag.kind];
  const text = fieldValue === undefined ? flag.text : quoteInField(fieldValue, flag.text);
  return { ...m, title: m.title.replace("{field}", () => fieldLabel).replace("{text}", () => text) };
}

interface Phrase {
  tokens: string[];
  canonical: string[];
}

// "70s" is one number token, so an age band never matches the bare number "70".
export const NUMBER = /^[0-9]+(?:[.:][0-9]+)*s?$/;
const TOKEN = /[0-9]+(?:[.:][0-9]+)*s(?![a-z0-9])|[0-9]+(?:[.:][0-9]+)*|[a-z0-9]+/g;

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
const NEGATIONS = new Set(rulesJson.negations);
const VITALS: string[][] = rulesJson.vitals.map(tokenize);
const LABEL_TOKENS = new Set([...rulesJson.labelWords, ...rulesJson.vitals].flatMap(tokenize));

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

/**
 * The words of a field value that a flag's normalized text came from: "ecg" in "12-lead done" is "12-lead",
 * "systolic blood pressure" in "SBP 178" is "SBP". Falls back to the flag's text. Vectors: shared/edit-tests.json.
 */
export function quoteInField(value: string, flagText: string): string {
  const needle = tokenize(flagText);
  const groups = canonicalGroups(value);
  if (needle.length === 0 || fold(value).length !== value.length) return flagText;
  const tokens: string[] = [];
  const groupOf: number[] = [];
  groups.forEach((g, i) => g.canonical.forEach((t) => (tokens.push(t), groupOf.push(i))));
  for (let i = 0; i + needle.length <= tokens.length; i++) {
    if (needle.every((t, j) => tokens[i + j] === t)) {
      return value.slice(groups[groupOf[i]].start, groups[groupOf[i + needle.length - 1]].end);
    }
  }
  return flagText;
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

/** The parts of a field value, split on ";" and ",". */
function subItems(value: string): string[] {
  return value.split(/[;,]/).map((i) => i.trim()).filter((i) => i.length > 0);
}

const hasVital = (tokens: string[]) => VITALS.some((v) => containsSequence(tokens, v));

function countSequence(haystack: string[], needle: string[]): number {
  let count = 0;
  for (let i = 0; i + needle.length <= haystack.length; ) {
    if (matchesAt(haystack, i, needle)) {
      count += 1;
      i += needle.length;
    } else i += 1;
  }
  return count;
}

const LABEL_GAP: number = rulesJson.labelGap;

/** True when her input gives this number to this vital sign ("SBP 178", "GCS is 14"). */
function labelledIn(source: string[], vital: string[], number: string): boolean {
  for (let i = 0; i + vital.length <= source.length; i++) {
    if (!matchesAt(source, i, vital)) continue;
    for (let k = 0; k <= LABEL_GAP; k++) {
      const t = source[i + vital.length + k];
      if (t === number) return true;
      if (t === undefined || NUMBER.test(t)) break;
    }
  }
  return false;
}

/** Numbers that follow a vital-sign label which her input gives a different number ("SBP 58" for "SBP 104, pulse 58"). */
function swappedNumbers(itemTokens: string[], source: string[]): string[] {
  const swapped: string[] = [];
  itemTokens.forEach((t, j) => {
    if (!NUMBER.test(t)) return;
    const labels = VITALS.filter((v) => j >= v.length && matchesAt(itemTokens, j - v.length, v));
    if (labels.length > 0 && !labels.some((v) => labelledIn(source, v, t))) swapped.push(t);
  });
  return swapped;
}

function checkField(field: FieldKey, value: string, source: string[], sourceNumbers: Set<string>): Flag[] {
  if (isNotStatedValue(value)) return [];
  const flags: Flag[] = [];
  const seen = new Set<string>();
  const add = (kind: FlagKind, text: string) => {
    const id = `${kind}:${text}`;
    if (seen.has(id)) return;
    seen.add(id);
    flags.push({ field, kind, text });
  };
  // Shape of each part: a label with no value, a vital sign outside Vital signs, or a part of
  // Vital signs with no vital-sign label (a bare number, or something that is not a vital sign).
  // A label-only part gets that one flag; its words are not checked again as terms.
  const tokens: string[] = [];
  for (const item of subItems(value)) {
    const itemTokens = canonicalize(item);
    if (itemTokens.length === 0 || isNotStatedValue(item)) continue;
    if (itemTokens.every((t) => LABEL_TOKENS.has(t))) {
      add("label", item);
      continue;
    }
    if (field === "vitalSigns" && !hasVital(itemTokens)) add("unlabelled", item);
    else if (field !== "vitalSigns" && hasVital(itemTokens) && itemTokens.some((t) => NUMBER.test(t))) add("place", item);
    for (const n of swappedNumbers(itemTokens, source)) add("number", n);
    tokens.push(...itemTokens, "|");
  }
  let i = 0;
  while (i < tokens.length) {
    if (NUMBER.test(tokens[i])) {
      if (!sourceNumbers.has(tokens[i])) add("number", tokens[i]);
      i += 1;
      continue;
    }
    if (NEGATIONS.has(tokens[i])) {
      // "no injuries" is hers only if she said "no" next to the same word.
      const before = i > 0 && containsSequence(source, [tokens[i - 1], tokens[i]]);
      const after = i + 1 < tokens.length && containsSequence(source, [tokens[i], tokens[i + 1]]);
      if (!before && !after) add("term", tokens[i]);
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

/** Only what she said: values and shapes in the alert that her input does not support. */
export function checkAlert(fields: AlertFields, source: string): Flag[] {
  const sourceTokens = canonicalize(source);
  const sourceNumbers = new Set(sourceTokens.filter((t) => NUMBER.test(t)));
  return FIELDS.flatMap((f) => checkField(f.key, fields[f.key], sourceTokens, sourceNumbers));
}

const MISSING_GAP: number = rulesJson.missingGap;

/**
 * Everything she said: numbers and listed terms of the note must be in the alert at least as often
 * as she said them (a side said twice must be there twice), and a negation of hers must still stand
 * next to the same word. Neighbouring missing values become one flag, in her own words ("glucose 112").
 */
export function checkMissing(fields: AlertFields, note: string): Flag[] {
  const alert: string[] = [];
  for (const f of FIELDS) {
    if (!isNotStatedValue(fields[f.key])) alert.push(...canonicalize(fields[f.key]), "|");
  }
  const groups = canonicalGroups(note);
  const tokens: string[] = [];
  const groupOf: number[] = [];
  groups.forEach((g, index) => {
    for (const t of g.canonical) {
      tokens.push(t);
      groupOf.push(index);
    }
  });
  // Per group: undefined = not a checked value, true = missing, false = present.
  const missing = new Array<boolean | undefined>(groups.length).fill(undefined);
  const mark = (from: number, to: number, isMissing: boolean) => {
    for (let g = groupOf[from]; g <= groupOf[to]; g++) missing[g] = missing[g] === true || isMissing;
  };
  const said = new Map<string, number>();
  /** True when the alert holds this value fewer times than she has said it so far. */
  const short = (value: string[]) => {
    const key = value.join(" ");
    const count = (said.get(key) ?? 0) + 1;
    said.set(key, count);
    return countSequence(alert, value) < count;
  };
  let i = 0;
  while (i < tokens.length) {
    if (NEGATIONS.has(tokens[i])) {
      const before = i > 0 && containsSequence(alert, [tokens[i - 1], tokens[i]]);
      const after = i + 1 < tokens.length && containsSequence(alert, [tokens[i], tokens[i + 1]]);
      if (!before && !after) mark(i, Math.min(i + 1, tokens.length - 1), true);
      i += 1;
      continue;
    }
    const term = TERMS.find((t) => matchesAt(tokens, i, t));
    if (term) {
      mark(i, i + term.length - 1, short(term));
      i += term.length;
    } else {
      if (NUMBER.test(tokens[i])) mark(i, i, short([tokens[i]]));
      i += 1;
    }
  }
  const flags: Flag[] = [];
  const seen = new Set<string>();
  const sameLength = fold(note).length === note.length;
  let g = 0;
  while (g < groups.length) {
    if (missing[g] !== true) {
      g += 1;
      continue;
    }
    let end = g;
    for (let next = g + 1; next < groups.length && next - end <= MISSING_GAP + 1; next++) {
      // One flag per statement: never join across a sentence end or a semicolon.
      if (/[.;]\s|\n/.test(fold(note).slice(groups[next - 1].end, groups[next].start))) break;
      if (missing[next] === true) end = next;
      else if (missing[next] === false) break;
    }
    // Offsets belong to the normalized text; if normalizing changed the length, quote the normalized words.
    const text = sameLength
      ? note.slice(groups[g].start, groups[end].end)
      : groups.slice(g, end + 1).flatMap((x) => x.canonical).join(" ");
    if (!seen.has(text)) {
      seen.add(text);
      flags.push({ field: "note", kind: "missing", text });
    }
    g = end + 1;
  }
  return flags;
}

/** Both directions: what the review screen shows and what blocks sending. */
export function checkDraft(fields: AlertFields, alertTypeLabel: string, note: string): Flag[] {
  return [...checkAlert(fields, sourceText(alertTypeLabel, note)), ...checkMissing(fields, note)];
}

/**
 * Canonical tokens of the alert that matched the source, used to highlight
 * in the medic's note which of her words ended up in the alert.
 */
export function usedSourceTokens(fields: AlertFields): Set<string> {
  const used = new Set<string>();
  for (const f of FIELDS) {
    if (isNotStatedValue(fields[f.key] ?? "not stated")) continue;
    for (const t of canonicalize(fields[f.key])) used.add(t);
    // "ETA 35 min": the label word she said reached the alert as the ETA line.
    if (f.key === "eta") used.add("eta");
  }
  return used;
}

const VITALS_LONGEST_FIRST: string[][] = [...VITALS].sort((a, b) => b.length - a.length);

/** The vital-sign label of a list item, canonical ("SBP 178" "systolic blood pressure"); null if it has none. */
export function vitalLabel(item: string): string | null {
  const tokens = canonicalize(item);
  for (let i = 0; i < tokens.length; i++) {
    const hit = VITALS_LONGEST_FIRST.find((v) => matchesAt(tokens, i, v));
    if (hit) return hit.join(" ");
  }
  return null;
}
