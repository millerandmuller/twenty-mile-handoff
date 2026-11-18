// Scores saved model outputs ({ "<variant>:<scenarioId>": [{ out }] }) with the shared parser and check,
// plus the dossier expectations per scenario. Usage: npx vite-node scripts/score-outputs.ts <file.json>
import { readFileSync } from "node:fs";
import scenarios from "../../shared/scenarios/scenarios.json";
import { checkAlert, sourceText } from "../src/core/check";
import { NOT_STATED, alertTypeLabel } from "../src/core/format";
import { parseAlertOutput } from "../src/core/parse";

// Numbers that must appear in Vital signs and nowhere else (dossier test cases T-01..T-03).
const VITALS: Record<string, string[]> = { "T-01": ["178", "96", "14", "112"], "T-02": ["88", "124", "13"], "T-03": ["104", "58", "93"] };

const file = process.argv[2];
if (!file) throw new Error("Pass the outputs JSON file.");
const runs: Record<string, { out: string }[]> = JSON.parse(readFileSync(file, "utf8"));
const byId = new Map(scenarios.scenarios.map((s) => [s.id, s]));

const summary: Record<string, { runs: number; clean: number; flagged: number; missingVital: number; duplicatedVital: number; noTrend: number }> = {};
for (const [key, list] of Object.entries(runs)) {
  const [variant, id] = key.split(":");
  const s = byId.get(id)!;
  const row = (summary[variant] ??= { runs: 0, clean: 0, flagged: 0, missingVital: 0, duplicatedVital: 0, noTrend: 0 });
  for (const { out } of list) {
    const f = parseAlertOutput(out);
    const flags = checkAlert(f, sourceText(alertTypeLabel(s.alertType), s.note));
    const missing = VITALS[id].filter((n) => !new RegExp(`\\b${n}\\b`).test(f.vitalSigns));
    const duplicated = VITALS[id].filter((n) => new RegExp(`\\b${n}\\b`).test(f.presentCondition));
    const noTrend = f.trend === NOT_STATED;
    row.runs += 1;
    if (flags.length) row.flagged += 1;
    if (missing.length) row.missingVital += 1;
    if (duplicated.length) row.duplicatedVital += 1;
    if (noTrend) row.noTrend += 1;
    if (!flags.length && !missing.length && !duplicated.length && !noTrend) row.clean += 1;
    if (flags.length || missing.length) {
      console.log(`${key}: flags=[${flags.map((x) => `${x.field}:${x.text}`).join(", ")}] missing=[${missing.join(",")}]`);
    }
  }
}
console.table(summary);
