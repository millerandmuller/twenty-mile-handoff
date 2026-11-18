import { describe, expect, it } from "vitest";
import editTests from "../../../shared/edit-tests.json";
import etaTests from "../../../shared/eta-tests.json";
import { usedSourceTokens } from "./check";
import { emptyFields, hasContent, type AlertFields } from "./format";
import { markUsedWords, removeFlagged } from "./edit";
import { etaMinutesFrom } from "./time";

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
