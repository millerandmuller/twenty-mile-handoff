import { describe, expect, it } from "vitest";
import { arrivalAt, countdownText, minutesWithoutSignal } from "./time";

describe("time", () => {
  const written = new Date("2026-11-18T14:21:00Z");
  it("counts down to writtenAt + ETA", () => {
    const arrival = arrivalAt(written, 35);
    expect(countdownText(arrival, new Date("2026-11-18T14:30:30Z"))).toBe("Arrives in 25:30");
    expect(countdownText(arrival, new Date("2026-11-18T15:00:00Z"))).toBe("Arrival time reached");
    expect(countdownText(arrivalAt(written, null), written)).toBe("ETA not stated");
  });
  it("ignores unusable ETAs and dates on the board", () => {
    expect(arrivalAt(written, 99999999999999)).toBeNull();
    expect(arrivalAt(written, "abc")).toBeNull();
    expect(arrivalAt(new Date(NaN), 35)).toBeNull();
  });
  it("measures the dead-zone delay", () => {
    expect(minutesWithoutSignal(written, new Date("2026-11-18T14:29:10Z"))).toBe(8);
    expect(minutesWithoutSignal(written, null)).toBe(0);
  });
});
