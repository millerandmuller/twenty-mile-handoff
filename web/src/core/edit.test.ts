import { describe, expect, it } from "vitest";
import editTests from "../../../shared/edit-tests.json";
import etaTests from "../../../shared/eta-tests.json";
import { quoteInField, usedSourceTokens } from "./check";
import { emptyFields, hasContent, type AlertFields } from "./format";
import { markUsedWords, removeFlagged } from "./edit";
import { canUpdate, etaMinutesFrom } from "./time";
import updateTests from "../../../shared/update-tests.json";
import { etaChange } from "./update";

describe("removeFlagged (shared vectors)", () => {
  for (const c of editTests.remove) {
    it(c.name, () => expect(removeFlagged(c.value, c.flagged)).toBe(c.expected));
  }
});

describe("hasContent (shared vectors)", () => {
  for (const c of editTests.content) {
    it(c.name, () => expect(hasContent(c.fields as AlertFields)).toBe(c.hasContent));
  }
});

describe("etaMinutesFrom (shared vectors)", () => {
  for (const c of etaTests.cases) {
    it(c.eta, () => expect(etaMinutesFrom(c.eta)).toBe(c.minutes));
  }
});

describe("markUsedWords", () => {
  it("marks note words whose canonical form is in the alert", () => {
    const fields = emptyFields();
    fields.vitalSigns = "pulse oximetry 96%; GCS 14";
    const words = markUsedWords("pulse ox 96%, glucose 112", usedSourceTokens(fields));
    expect(words.filter((w) => w.used).map((w) => w.text)).toEqual(["pulse", "ox", "96%,"]);
    expect(words.map((w) => w.text).join("")).toBe("pulse ox 96%, glucose 112");
  });
});

describe("quoting a flagged term as written in the alert (shared vectors)", () => {
  for (const c of editTests.quote) {
    it(c.name, () => expect(quoteInField(c.value, c.flag)).toBe(c.expected));
  }
});

describe("marking her words that reached the alert (shared vectors)", () => {
  for (const c of editTests.marking) {
    it(c.name, () => {
      const fields = { ...emptyFields(), ...c.fields } as AlertFields;
      const words = markUsedWords(c.note, usedSourceTokens(fields));
      expect(words.filter((w) => !w.used && w.text.trim() !== "").map((w) => w.text)).toEqual(c.unmarked);
    });
  }
});

describe("ETA change and the update window (shared vectors)", () => {
  for (const c of updateTests.eta) {
    it(`eta: ${c.name}`, () => expect(etaChange(c.before, c.after)).toBe(c.expected));
  }
  for (const c of etaTests.window) {
    it(`window: ${c.name}`, () => {
      const updates = c.updates.map((u) => ({ writtenAt: new Date(u.writtenAt), etaMinutes: u.eta }));
      expect(canUpdate({ writtenAt: new Date(c.writtenAt), etaMinutes: c.eta }, updates, new Date(c.now))).toBe(c.expected);
    });
  }
});
