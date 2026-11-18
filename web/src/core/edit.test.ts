import { describe, expect, it } from "vitest";
import { usedSourceTokens } from "./check";
import { emptyFields } from "./format";
import { markUsedWords, removeFlagged } from "./edit";

describe("removeFlagged", () => {
  it("removes the semicolon item holding a flagged number", () => {
    expect(removeFlagged("SBP 210; pulse oximetry 96%; GCS 14", "210")).toBe("pulse oximetry 96%; GCS 14");
  });
  it("removes a comma item holding a flagged term", () => {
    expect(removeFlagged("SBP falling since scene, possible shock", "shock")).toBe("SBP falling since scene");
  });
  it("matches a flagged term through synonyms", () => {
    expect(removeFlagged("aspirin given; IV in", "intravenous")).toBe("aspirin given");
  });
  it("reads not stated when nothing is left", () => {
    expect(removeFlagged("anterior STEMI", "anterior")).toBe("not stated");
  });
});

describe("markUsedWords", () => {
  it("marks note words whose canonical form is in the alert", () => {
    const fields = emptyFields();
    fields.vitalSigns = "pulse oximetry 96%; GCS 14";
    const words = markUsedWords("pulse ox 96%, glucose 112", usedSourceTokens(fields));
    const used = words.filter((w) => w.used).map((w) => w.text);
    expect(used).toEqual(["pulse", "ox", "96%,"]);
    expect(words.map((w) => w.text).join("")).toBe("pulse ox 96%, glucose 112");
  });
});
