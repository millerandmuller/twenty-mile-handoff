import { describe, expect, it } from "vitest";
import checkTests from "../../../shared/check-tests.json";
import parseTests from "../../../shared/parse-tests.json";
import scenarios from "../../../shared/scenarios/scenarios.json";
import { checkAlert, canonicalize, sourceText } from "./check";
import { alertTypeLabel, type AlertFields } from "./format";
import { parseAlertOutput } from "./parse";
import { buildPrompt, noteTooLong } from "./prompt";

describe("check (shared vectors)", () => {
  for (const c of checkTests.cases) {
    it(c.name, () => {
      const flags = checkAlert(c.fields as AlertFields, sourceText(alertTypeLabel(c.alertType), c.note));
      expect(flags.map((f) => `${f.field}:${f.kind}:${f.text}`)).toEqual(c.flags);
    });
  }
});

describe("parse (shared vectors)", () => {
  for (const c of parseTests.cases) {
    it(c.name, () => {
      expect(parseAlertOutput(c.output)).toEqual(c.fields);
    });
  }
});

describe("canonicalize", () => {
  it("expands abbreviations once, longest first", () => {
    expect(canonicalize("12 lead ECG")).toEqual(["12", "lead", "ecg"]);
    expect(canonicalize("12-lead")).toEqual(["12", "lead", "ecg"]);
    expect(canonicalize("o2 sat 93%")).toEqual(["pulse", "oximetry", "93"]);
    expect(canonicalize("facial droop R")).toEqual(["facial", "droop", "right"]);
  });
});

describe("prompt", () => {
  it("fills alert type and note and stays short for every scenario", () => {
    for (const s of scenarios.scenarios) {
      const p = buildPrompt(s.alertType, s.note);
      expect(p).toContain(s.note);
      expect(p).not.toContain("{{");
      expect(noteTooLong(s.note)).toBe(false);
      // about 4 characters per token: stay well under the 1,500-token cap from the brief
      expect(p.length / 4).toBeLessThan(1500);
    }
  });
});
