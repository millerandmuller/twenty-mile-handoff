// The ride as one thin line on each card: written, the hatched stretch until the server received it,
// received, acknowledged, each update and its acknowledgement, and now moving toward the arrival.
// Every mark comes from a stored field (core/ride.ts); the label says "not sent", never "no signal".
import { currentArrival } from "../core/time";
import { nowPosition, rideLine, type RideItem, type RideMark } from "../core/ride";
import { clockTime, h } from "./dom";

interface Timed {
  writtenAt: Date;
  receivedAt: Date | null;
  acknowledgedAt: Date | null;
  etaMinutes: unknown;
}

const KIND_TEXT: Record<RideMark["kind"], string> = { written: "written", received: "received", acknowledged: "acknowledged" };

const pct = (p: number) => `${(p * 100).toFixed(2)}%`;

/** Left-anchored in the first half, right-anchored in the second, so a label never runs off the line. */
function placed(from: number, to: number): string {
  return from <= 0.5 ? `left:${pct(from)}` : `right:${pct(1 - to)}`;
}

export function rideElement(alert: Timed, updates: (Timed & { number: number })[], now: Date, compact = false): HTMLElement | null {
  const items: RideItem[] = [
    { item: "Alert", writtenAt: alert.writtenAt, receivedAt: alert.receivedAt, acknowledgedAt: alert.acknowledgedAt },
    ...updates.map((u) => ({ item: `Update ${u.number}`, writtenAt: u.writtenAt, receivedAt: u.receivedAt, acknowledgedAt: u.acknowledgedAt })),
  ];
  const arrival = currentArrival(alert, updates);
  const ride = rideLine(items, arrival, now);
  if (!ride) return null;
  const many = items.length > 1;

  const track = h("div", { class: "ride-track", "aria-hidden": "true" });
  for (const s of ride.stretches.filter((x) => x.hatched)) {
    track.append(h("span", { class: "ride-gap", style: `left:${pct(s.from)};width:${pct(Math.max(0, s.to - s.from))}` }));
  }
  if (ride.arrival && ride.arrival.getTime() < ride.end.getTime()) {
    track.append(h("span", { class: "ride-arrival", style: `left:${pct((ride.arrival.getTime() - ride.start.getTime()) / (ride.end.getTime() - ride.start.getTime()))}` }));
  }
  for (const m of ride.marks) {
    const update = m.item !== "Alert";
    track.append(
      h("span", {
        class: `ride-dot ${m.kind}${update ? " update" : ""}`,
        style: `left:${pct(m.pos)}`,
        title: `${m.item} ${KIND_TEXT[m.kind]} ${clockTime(m.at)}`,
      }),
    );
  }
  const nowMark = h("span", {
    class: "ride-now",
    // Without a stated arrival there is nothing to move toward: no data, no marker.
    "data-start": ride.arrival ? ride.start.toISOString() : undefined,
    "data-end": ride.arrival ? ride.end.toISOString() : undefined,
    style: ride.now === null ? "display:none" : `left:${pct(ride.now)}`,
  });
  track.append(nowMark);

  const labels = h(
    "div",
    { class: "ride-labels" },
    ...ride.stretches.map((s) =>
      h("span", { class: s.hatched ? "gap-label" : "", style: placed(s.from, s.to) }, many ? `${s.item}: ${s.label}` : s.label),
    ),
  );
  labels.style.height = `${ride.stretches.length * 1.35}em`;
  ride.stretches.forEach((_, k) => ((labels.children[k] as HTMLElement).style.top = `${k * 1.35}em`));

  const ends = h(
    "div",
    { class: "ride-ends" },
    h("span", {}, clockTime(ride.start)),
    ride.arrival ? h("span", {}, `arrival ${clockTime(ride.arrival)}`) : h("span", {}, "ETA not stated"),
  );

  // Read aloud as text: every stored time in order, with the stretch labels.
  const spoken = items
    .map((i, k) => {
      const s = ride.stretches[k];
      const parts = [`${i.item} written ${clockTime(i.writtenAt)}`, s.label];
      if (i.receivedAt) parts.push(`received ${clockTime(i.receivedAt)}`);
      if (i.acknowledgedAt) parts.push(`acknowledged ${clockTime(i.acknowledgedAt)}`);
      return parts.join(", ");
    })
    .join(". ");
  return h(
    "div",
    { class: `ride${compact ? " compact" : ""}`, role: "img", "aria-label": `${spoken}.${ride.arrival ? ` Arrival ${clockTime(ride.arrival)}.` : ""}` },
    track,
    labels,
    ends,
  );
}

/** Moves every now marker inside root; called with the countdown tick. */
export function tickRideLines(root: HTMLElement, now: Date): void {
  for (const el of root.querySelectorAll<HTMLElement>(".ride-now")) {
    if (!el.dataset.start || !el.dataset.end) continue;
    const p = nowPosition(new Date(el.dataset.start ?? ""), new Date(el.dataset.end ?? ""), now);
    if (p === null) el.style.display = "none";
    else {
      el.style.display = "";
      el.style.left = pct(p);
    }
  }
}
