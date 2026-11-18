import { describe, expect, it } from "vitest";
import { arrivalAt, countdownText, etaMinutesFrom, minutesWithoutSignal } from "./time";

describe("time", () => {
  const written = new Date("2026-11-18T14:21:00Z");
  it("counts down to writtenAt + ETA", () => {
    const arrival = arrivalAt(written, 35);
    expect(countdownText(arrival, new Date("2026-11-18T14:30:30Z"))).toBe("Arrives in 25:30");
    expect(countdownText(arrival, new Date("2026-11-18T15:00:00Z"))).toBe("Arrival time reached");
    expect(countdownText(arrivalAt(written, null), written)).toBe("ETA not stated");
  });
  it("reads the ETA number", () => {
    expect(etaMinutesFrom("35 min")).toBe(35);
    expect(etaMinutesFrom("not stated")).toBeNull();
  });
  it("measures the dead-zone delay", () => {
    expect(minutesWithoutSignal(written, new Date("2026-11-18T14:29:10Z"))).toBe(8);
    expect(minutesWithoutSignal(written, null)).toBe(0);
  });
});
