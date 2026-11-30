import { describe, expect, it } from "vitest";
import rideTests from "../../../shared/ride-tests.json";
import { rideLine, stretchLabel } from "./ride";

const date = (s: string | null) => (s === null ? null : new Date(s));

describe("the ride as one line (shared vectors)", () => {
  for (const c of rideTests.labels) {
    it(`label: ${c.name}`, () => expect(stretchLabel(new Date(c.writtenAt), date(c.receivedAt)).label).toBe(c.expected));
  }
  for (const c of rideTests.lines) {
    it(`line: ${c.name}`, () => {
      const items = c.items.map((i) => ({
        item: i.item,
        writtenAt: new Date(i.writtenAt),
        receivedAt: date(i.receivedAt),
        acknowledgedAt: date(i.acknowledgedAt),
      }));
      const ride = rideLine(items, date(c.arrival), new Date(c.now));
      expect(ride).not.toBeNull();
      if (!ride) return;
      expect(ride.end.toISOString()).toBe(new Date(c.expected.end).toISOString());
      if (c.expected.now === null) expect(ride.now).toBeNull();
      else expect(ride.now).toBeCloseTo(c.expected.now, 4);
      expect(ride.marks.map((m) => [m.item, m.kind])).toEqual(c.expected.marks.map((m) => [m.item, m.kind]));
      ride.marks.forEach((m, k) => expect(m.pos).toBeCloseTo(c.expected.marks[k].pos, 4));
      expect(ride.stretches.map((s) => [s.item, s.label, s.hatched])).toEqual(c.expected.stretches.map((s) => [s.item, s.label, s.hatched]));
      ride.stretches.forEach((s, k) => {
        expect(s.from).toBeCloseTo(c.expected.stretches[k].from, 4);
        expect(s.to).toBeCloseTo(c.expected.stretches[k].to, 4);
      });
    });
  }
  it("draws nothing without items", () => expect(rideLine([], null, new Date())).toBeNull());
});
