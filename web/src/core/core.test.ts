import { describe, expect, it } from "vitest";
import checkTests from "../../../shared/check-tests.json";
import parseTests from "../../../shared/parse-tests.json";
import scenarios from "../../../shared/scenarios/scenarios.json";
import { checkAlert, checkDraft, canonicalize, flagId, flagMessage, sourceText, type Flag } from "./check";
import { alertTypeLabel, type AlertFields } from "./format";
import { parseAlertOutput } from "./parse";
import { buildPrompt, noteTooLong } from "./prompt";
import updateTests from "../../../shared/update-tests.json";
import { checkUpdate, mergeUpdate, vitalChanges } from "./update";
import traceTests from "../../../shared/trace-tests.json";
import { cloudErrorKind, modelLabel, traceText, type Platform, type TraceSource, type TraceStep } from "./trace";

describe("check (shared vectors)", () => {
  for (const c of checkTests.cases) {
    it(c.name, () => {
      const flags = checkAlert(c.fields as AlertFields, sourceText(alertTypeLabel(c.alertType), c.note));
      expect(flags.map((f) => `${f.field}:${f.kind}:${f.text}`)).toEqual(c.flags);
    });
  }
});

describe("check in both directions (shared vectors)", () => {
  for (const c of checkTests.draft) {
    it(c.name, () => {
      expect(checkDraft(c.fields as AlertFields, alertTypeLabel(c.alertType), c.note).map(flagId)).toEqual(c.flags);
    });
  }
  it("has words for every kind of flag", () => {
    const flag: Flag = { field: "note", kind: "missing", text: "glucose 112" };
    expect(flagMessage(flag, "").title).toBe("“glucose 112” is not in the alert.");
    expect(flagMessage({ field: "vitalSigns", kind: "number", text: "210" }, "Vital signs").title).toBe("“210” in Vital signs.");
  });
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
    expect(canonicalize("60s male, 60 mins")).toEqual(["60s", "male", "60", "minutes"]);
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

describe("update after the first alert (shared vectors)", () => {
  for (const c of updateTests.merge) {
    it(`merge: ${c.name}`, () => {
      expect(mergeUpdate(c.base as AlertFields, c.update as AlertFields)).toEqual(c.expected);
    });
  }
  for (const c of updateTests.changes) {
    it(`changes: ${c.name}`, () => {
      expect(vitalChanges(c.before, c.after).map((x) => [x.text, x.changed])).toEqual(c.expected);
    });
  }
  for (const c of updateTests.check) {
    it(`check over both notes: ${c.name}`, () => {
      expect(checkUpdate(c.fields as AlertFields, alertTypeLabel(c.alertType), c.notes, c.update).map(flagId)).toEqual(c.flags);
    });
  }
});

describe("badge, trace line and quota check (shared vectors)", () => {
  for (const c of traceTests.labels) {
    it(`label ${c.source} ${c.platform}`, () => expect(modelLabel(c.source as TraceSource, c.platform as Platform)).toBe(c.expected));
  }
  for (const c of traceTests.traces) {
    it(`trace: ${c.name}`, () => expect(traceText(c.steps as TraceStep[])).toBe(c.expected));
  }
  for (const c of traceTests.errors) {
    it(`cloud error ${c.expected}: ${c.text.slice(0, 40)}`, () => expect(cloudErrorKind(c.text)).toBe(c.expected));
  }
});
