import { describe, expect, it } from "vitest";
import vectors from "../../../shared/limit-tests.json";
import { emptyFields, type AlertFields, type FieldKey } from "./format";
import { FIELD_MAX, NOTE_MAX, likelyCauses, limitViolations, rejectedRecord, rejectionText, violationText, type LinkedAlert, type RejectedKind } from "./limits";

type Text = { unit: string; times: number };
const text = (t?: Text, fallback = "x") => (t ? t.unit.repeat(t.times) : fallback);

function fields(over: Record<string, Text | undefined> = {}, drop: string[] = []): AlertFields {
  const f = emptyFields();
  for (const [key, value] of Object.entries(over)) f[key as FieldKey] = text(value);
  for (const key of drop) delete (f as Partial<AlertFields>)[key as FieldKey];
  return f;
}

describe("length limits (shared vectors)", () => {
  it("are the limits of the rules", () => {
    expect([FIELD_MAX, NOTE_MAX]).toEqual([vectors.limits.field, vectors.limits.note]);
  });
  for (const c of vectors.violations) {
    it(c.name, () => {
      const found = limitViolations(fields(c.fields as Record<string, Text>), text(c.note));
      expect(found.map((v) => `${v.field} ${v.length} ${v.max}`)).toEqual(c.expected);
    });
  }
  it("names the field", () => {
    for (const c of vectors.violationTexts) {
      expect(violationText({ field: c.field as FieldKey | "note", length: c.length, max: c.max }, c.label)).toBe(c.expected);
    }
  });
});

describe("refused write (shared vectors)", () => {
  for (const c of vectors.messages) {
    it(`message: ${c.name}`, () => {
      expect(
        rejectionText({ kind: c.kind as RejectedKind, type: c.type, number: c.number, written: c.written, refused: c.refused, code: c.code }),
      ).toBe(c.expected);
    });
  }
  for (const c of vectors.causes as Array<Record<string, any>>) {
    it(`cause: ${c.name}`, () => {
      expect(
        likelyCauses({
          code: c.code,
          fields: fields(c.fields, c.drop),
          note: text(c.note),
          trace: c.trace ? text(c.trace) : null,
          number: c.number ?? null,
          etaMinutes: c.etaMinutes ?? null,
          ageSeconds: c.ageSeconds ?? 60,
          unitMatches: c.unitMatches ?? true,
          linkedAlert: (c.linkedAlert ?? null) as LinkedAlert | null,
        }),
      ).toEqual(c.expected);
    });
  }
});

describe("saved diagnosis (shared vectors)", () => {
  it("holds only the listed keys: no user id, no error text, no token", () => {
    // The write as the app sends it, plus things that must never be saved.
    const written = {
      alertType: "stroke", fields: emptyFields(), sourceText: "note", inferenceSource: "on_device", confirmedFlags: [],
      etaMinutes: 15, unitId: "12", unitUid: "secret-uid", platform: "web", trace: "t", alertId: "a1", number: 2,
      token: "secret-token", email: "secret@example.org",
    };
    const record = rejectedRecord(written, {
      kind: "update", documentId: "u1", writtenAt: new Date(0), refusedAt: new Date(1000), errorCode: "permission-denied",
      unitMatches: true, linkedAlert: "listed", likelyCauses: [],
    });
    expect(Object.keys(record).sort()).toEqual(vectors.recordKeys);
    expect(JSON.stringify(record)).not.toContain("secret");
  });
});
