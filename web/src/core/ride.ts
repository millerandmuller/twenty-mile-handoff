// The ride as one line: from the first written time to the stated arrival. Pure, no clock of its own.
// Only stored timestamps are placed; "now" is the only mark that is not stored. Mirrors
// ios/HandoffCore/Sources/HandoffCore/Ride.swift; vectors in shared/ride-tests.json.

/** The alert or one update, with the three times the documents store. */
export interface RideItem {
  /** "Alert" or "Update 2". */
  item: string;
  writtenAt: Date;
  /** Server time; null while the write is still queued on the phone. */
  receivedAt: Date | null;
  acknowledgedAt: Date | null;
}

export type RideMarkKind = "written" | "received" | "acknowledged";

export interface RideMark {
  item: string;
  kind: RideMarkKind;
  at: Date;
  /** 0 at the first written time, 1 at the end of the line. */
  pos: number;
}

/** What happened between writing and the server receiving it, per item. */
export interface RideStretch {
  item: string;
  /** "not sent for 12 min", "sent at once" or "not sent yet". Never a claim about coverage. */
  label: string;
  minutes: number;
  from: number;
  to: number;
  /** True when there is a stretch to draw (hatched); false for "sent at once". */
  hatched: boolean;
}

export interface Ride {
  start: Date;
  end: Date;
  /** The stated arrival, if any; the line ends there unless a stored time lies later. */
  arrival: Date | null;
  marks: RideMark[];
  stretches: RideStretch[];
  /** Position of now, while now lies on the line and an arrival is stated; else null. */
  now: number | null;
}

/** Below this, written and received count as one moment: "sent at once". */
const AT_ONCE_MS = 60_000;

/** Whole minutes between writing and receiving, as the stretch label says them. */
export function notSentMinutes(writtenAt: Date, receivedAt: Date): number {
  return Math.round((receivedAt.getTime() - writtenAt.getTime()) / 60_000);
}

export function stretchLabel(writtenAt: Date, receivedAt: Date | null): { label: string; minutes: number; hatched: boolean } {
  if (!receivedAt) return { label: "not sent yet", minutes: 0, hatched: true };
  if (receivedAt.getTime() - writtenAt.getTime() < AT_ONCE_MS) return { label: "sent at once", minutes: 0, hatched: false };
  const minutes = notSentMinutes(writtenAt, receivedAt);
  return { label: `not sent for ${minutes} min`, minutes, hatched: true };
}

/** Null when there is nothing to draw. */
export function rideLine(items: RideItem[], arrival: Date | null, now: Date): Ride | null {
  if (items.length === 0) return null;
  const start = items[0].writtenAt;
  const stored = items.flatMap((i) => [i.writtenAt, i.receivedAt, i.acknowledgedAt]).filter((d): d is Date => d !== null);
  const latest = Math.max(...stored.map((d) => d.getTime()));
  // A queued item's stretch runs to now, so the line must reach now as well.
  const queued = items.some((i) => !i.receivedAt);
  let endMs = Math.max(latest, arrival ? arrival.getTime() : latest, queued ? now.getTime() : latest);
  // Everything at one moment and no arrival: a one-minute line keeps the marks apart from nothing.
  if (endMs - start.getTime() < AT_ONCE_MS) endMs = start.getTime() + AT_ONCE_MS;
  const span = endMs - start.getTime();
  const pos = (d: Date) => Math.min(1, Math.max(0, (d.getTime() - start.getTime()) / span));

  const marks: RideMark[] = [];
  const stretches: RideStretch[] = [];
  for (const i of items) {
    marks.push({ item: i.item, kind: "written", at: i.writtenAt, pos: pos(i.writtenAt) });
    if (i.receivedAt) marks.push({ item: i.item, kind: "received", at: i.receivedAt, pos: pos(i.receivedAt) });
    if (i.acknowledgedAt) marks.push({ item: i.item, kind: "acknowledged", at: i.acknowledgedAt, pos: pos(i.acknowledgedAt) });
    const s = stretchLabel(i.writtenAt, i.receivedAt);
    stretches.push({ item: i.item, ...s, from: pos(i.writtenAt), to: pos(i.receivedAt ?? now) });
  }
  const nowPos = arrival && now.getTime() >= start.getTime() && now.getTime() <= endMs ? pos(now) : null;
  return { start, end: new Date(endMs), arrival, marks, stretches, now: nowPos };
}

/** Where "now" sits on a line that was drawn earlier; null once it has run past the end. */
export function nowPosition(start: Date, end: Date, now: Date): number | null {
  const span = end.getTime() - start.getTime();
  if (span <= 0 || now.getTime() < start.getTime() || now.getTime() > end.getTime()) return null;
  return (now.getTime() - start.getTime()) / span;
}
