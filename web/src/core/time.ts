// Pure time helpers for the board's arrival countdown and the dead-zone line.

/** ETAs beyond this many minutes are treated as not stated (also guards the board against bad documents). */
export const MAX_ETA_MINUTES = 600;

function validEta(minutes: unknown): minutes is number {
  return typeof minutes === "number" && Number.isInteger(minutes) && minutes >= 0 && minutes <= MAX_ETA_MINUTES;
}

/** Arrival = the moment the medic confirmed the alert + the ETA she stated. Null if either is unusable. */
export function arrivalAt(writtenAt: Date, etaMinutes: unknown): Date | null {
  if (!validEta(etaMinutes) || Number.isNaN(writtenAt.getTime())) return null;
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

/** An alert without a stated ETA can be updated for this long after it was written. */
export const UPDATE_WINDOW_WITHOUT_ETA_MINUTES = 120;

/** The arrival the card counts down to: the latest update that states an ETA, else the alert's own. */
export function currentArrival(
  alert: { writtenAt: Date; etaMinutes: unknown },
  updates: { writtenAt: Date; etaMinutes: unknown }[],
): Date | null {
  const withEta = [...updates].reverse().find((u) => u.etaMinutes !== null && u.etaMinutes !== undefined);
  return withEta ? arrivalAt(withEta.writtenAt, withEta.etaMinutes) : arrivalAt(alert.writtenAt, alert.etaMinutes);
}

/**
 * "Update" is offered only while the stated arrival has not passed. Without any stated ETA, for
 * UPDATE_WINDOW_WITHOUT_ETA_MINUTES after the alert was written. Vectors: shared/eta-tests.json.
 */
export function canUpdate(
  alert: { writtenAt: Date; etaMinutes: unknown },
  updates: { writtenAt: Date; etaMinutes: unknown }[],
  now: Date,
): boolean {
  const arrival = currentArrival(alert, updates);
  const until = arrival ?? new Date(alert.writtenAt.getTime() + UPDATE_WINDOW_WITHOUT_ETA_MINUTES * 60_000);
  return now.getTime() < until.getTime();
}

/** Whole minutes between writing on the phone and the server receiving it. */
export function minutesWithoutSignal(writtenAt: Date, receivedAt: Date | null): number {
  if (!receivedAt) return 0;
  return Math.max(0, Math.round((receivedAt.getTime() - writtenAt.getTime()) / 60_000));
}

/** The ETA the medic stated, in minutes: "35 min" 35, "1 hour 30 min" 90, "2 hours" 120. Shared vectors: shared/eta-tests.json. */
export function etaMinutesFrom(eta: string): number | null {
  const text = eta.toLowerCase();
  const hours = text.match(/\b([0-9]+)\s*(?:h|hr|hrs|hour|hours)\b/);
  const mins = text.match(/\b([0-9]+)\s*(?:m|min|mins|minute|minutes)\b/);
  let total: number | null = null;
  if (hours || mins) {
    total = (hours ? Number(hours[1]) * 60 : 0) + (mins ? Number(mins[1]) : 0);
  } else {
    const bare = text.match(/[0-9]+/);
    total = bare ? Number(bare[0]) : null;
  }
  return validEta(total) ? total : null;
}
