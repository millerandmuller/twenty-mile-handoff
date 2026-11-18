// Pure time helpers for the board's arrival countdown and the dead-zone line.

/** Arrival = the moment the medic confirmed the alert + the ETA she stated. */
export function arrivalAt(writtenAt: Date, etaMinutes: number | null): Date | null {
  if (etaMinutes === null) return null;
  return new Date(writtenAt.getTime() + etaMinutes * 60_000);
}

export function countdownText(arrival: Date | null, now: Date): string {
  if (!arrival) return "ETA not stated";
  const seconds = Math.round((arrival.getTime() - now.getTime()) / 1000);
  if (seconds <= 0) return "Arrival time reached";
  const m = Math.floor(seconds / 60);
  const s = String(seconds % 60).padStart(2, "0");
  return `Arrives in ${m}:${s}`;
}

/** Whole minutes between writing on the phone and the server receiving it. */
export function minutesWithoutSignal(writtenAt: Date, receivedAt: Date | null): number {
  if (!receivedAt) return 0;
  return Math.max(0, Math.round((receivedAt.getTime() - writtenAt.getTime()) / 60_000));
}

/** The ETA number the medic stated, e.g. "35 min" gives 35. */
export function etaMinutesFrom(eta: string): number | null {
  const m = eta.match(/\d+/);
  return m ? Number(m[0]) : null;
}
