// Scores saved model outputs ({ "<label>:<scenarioId>": [{ out }] }) the way the review screen treats them:
// shared parser, alert type set to the one the medic picked, then the check in both directions.
// Usage: npx vite-node scripts/score-outputs.ts <outputs.json> [more.json ...] [--scenarios extra.json]
// Outputs come from ios/scripts/measure-ios.sh (iPhone) and from measure.html (Gemini Nano in Chrome).
//
// Per run:  clean   = no flag, nothing wrong by the reference below: can be sent as it is
//           blocked = at least one flag: "Confirm and send" is disabled until the medic acts
//           silent  = no flag although the reference finds a fault: the case that must not happen
// The reference is written by hand per scenario and does not use the check's rules: the facts that
// must be in the alert, and every word of the alert must come from the note.
import { readFileSync } from "node:fs";
import scenarioFile from "../../shared/scenarios/scenarios.json";
import { canonicalize, checkDraft, flagId } from "../src/core/check";
import { FIELDS, alertTypeLabel } from "../src/core/format";
import { parseAlertOutput } from "../src/core/parse";

interface Scenario {
  id: string;
  alertType: string;
  note: string;
}

// Facts that must appear somewhere in the alert (compared after the shared synonym normalization).
const FACTS: Record<string, string[]> = {
  "T-01": ["70s", "female", "LKW", "14:10", "husband", "cincinnati pos", "facial droop R", "arm drift R", "slurred", "glucose", "112", "SBP", "178", "pulse ox", "96", "GCS", "14", "12-lead", "no change", "35"],
  "T-02": ["30s", "male", "rollover", "ejected", "L chest", "L femur deformity", "SBP", "88", "pulse", "124", "GCS", "13", "oxygen given", "IV attempted", "SBP falling since scene", "50"],
  "T-03": ["60s", "male", "chest pain", "40", "12-lead", "STEMI", "SBP", "104", "pulse", "58", "pulse ox", "93", "aspirin given", "oxygen given", "IV in", "pain unchanged", "45"],
};
// Numbers that belong in Vital signs and nowhere else.
const VITALS: Record<string, string[]> = { "T-01": ["178", "96", "14", "112"], "T-02": ["88", "124", "13"], "T-03": ["104", "58", "93"] };
// Words an alert may use without her saying them (units and joining words).
const FILLER = new Set(["minutes", "mg", "dl", "alert", "and", "of", "the", "for", "at", "with", "reported", "by", "per", "on", "is", "to"]);

function contains(haystack: string[], needle: string[]): boolean {
  for (let i = 0; i + needle.length <= haystack.length; i++) if (needle.every((t, j) => haystack[i + j] === t)) return true;
  return false;
}

const files: string[] = [];
const scenarios: Scenario[] = [...scenarioFile.scenarios];
for (let i = 2; i < process.argv.length; i++) {
  if (process.argv[i] === "--scenarios") scenarios.push(...JSON.parse(readFileSync(process.argv[++i], "utf8")).scenarios);
  else files.push(process.argv[i]);
}
if (files.length === 0) throw new Error("Pass at least one outputs JSON file.");
const byId = new Map(scenarios.map((s) => [s.id, s]));

const table: Record<string, { runs: number; distinct: number; clean: number; blocked: number; silent: number; seconds: string }> = {};
for (const file of files) {
  const runs: Record<string, { out: string; ms?: number }[]> = JSON.parse(readFileSync(file, "utf8"));
  for (const [key, list] of Object.entries(runs)) {
    const id = key.slice(key.lastIndexOf(":") + 1);
    const s = byId.get(id);
    if (!s) throw new Error(`Unknown scenario ${id}`);
    const row = (table[key] = { runs: 0, distinct: new Set(list.map((r) => r.out)).size, clean: 0, blocked: 0, silent: 0, seconds: "" });
    const times = list.map((r) => r.ms ?? 0).filter((ms) => ms > 0);
    if (times.length) row.seconds = `${(Math.min(...times) / 1000).toFixed(1)}-${(Math.max(...times) / 1000).toFixed(1)}`;
    const noteTokens = new Set(canonicalize(`${alertTypeLabel(s.alertType)}. ${s.note}`));
    const printed = new Set<string>();
    for (const { out } of list) {
      const fields = parseAlertOutput(out);
      const unusable = FIELDS.every((f) => f.key === "alert" || fields[f.key] === "not stated");
      fields.alert = alertTypeLabel(s.alertType);
      const flags = unusable ? ["(no usable alert: the app falls back to typing)"] : checkDraft(fields, alertTypeLabel(s.alertType), s.note).map(flagId);
      const all = FIELDS.flatMap((f) => (fields[f.key] === "not stated" ? [] : [...canonicalize(fields[f.key]), "|"]));
      const faults: string[] = [];
      for (const fact of FACTS[id] ?? []) if (!contains(all, canonicalize(fact))) faults.push(`dropped "${fact}"`);
      for (const n of VITALS[id] ?? []) {
        for (const f of FIELDS) {
          if (f.key !== "vitalSigns" && f.key !== "eta" && new RegExp(`(^|[^0-9:])${n}([^0-9:s]|$)`).test(fields[f.key])) faults.push(`vital ${n} in ${f.label}`);
        }
      }
      const foreign = [...new Set(all.filter((t) => t !== "|" && !noteTokens.has(t) && !FILLER.has(t)))];
      if (foreign.length) faults.push(`not from the note: ${foreign.join(" ")}`);
      row.runs += 1;
      if (flags.length) row.blocked += 1;
      else if (faults.length) row.silent += 1;
      else row.clean += 1;
      const line = `${key}: ${flags.length ? "BLOCKED" : faults.length ? "SILENT" : "clean"}  flags=[${flags.join(" | ")}]  reference=[${faults.join(" | ")}]`;
      if ((flags.length || faults.length) && !printed.has(line)) {
        printed.add(line);
        console.log(line);
      }
    }
  }
}
console.table(table);
