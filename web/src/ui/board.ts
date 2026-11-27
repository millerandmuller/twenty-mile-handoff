// Hospital board: live incoming alerts, arrival countdown, "Acknowledged".
// No AI runs here (dealbreaker): the board only shows what the medic confirmed.
import type { User } from "firebase/auth";
import type { Firestore } from "firebase/firestore";
import { alertTypeLabel } from "../core/format";
import { arrivalAt, countdownText, minutesWithoutSignal } from "../core/time";
import { acknowledgeCard, watchBoardAlerts, watchBoardUpdates, type StoredAlert, type StoredUpdate } from "../services/alerts";
import { firebaseServices } from "../services/firebase";
import { fieldList, sourceBadge, traceLine } from "./alert-card";
import { clockTime, h, onlineState } from "./dom";
import { accountName, requireRole, signOutButton } from "./session";

function deadZoneLine(alert: StoredAlert): string {
  const written = `Written ${clockTime(alert.writtenAt)}`;
  if (!alert.receivedAt) return written;
  const received = `received ${clockTime(alert.receivedAt)}`;
  return minutesWithoutSignal(alert.writtenAt, alert.receivedAt) >= 1 ? `${written} without signal, ${received}` : `${written}, ${received}`;
}

/** "Update 2, written 14:58, received 15:02", then its acknowledgement time once there is one. */
function updateLine(u: StoredUpdate): HTMLElement {
  const received = u.receivedAt ? `, received ${clockTime(u.receivedAt)}` : "";
  const acked = u.status === "acknowledged" && u.acknowledgedAt ? ` · Acknowledged ${clockTime(u.acknowledgedAt)}` : "";
  return h(
    "div",
    { class: "update-line" },
    h("p", { class: "meta" }, `Update ${u.number}, written ${clockTime(u.writtenAt)}${received} · `, sourceBadge(u.inferenceSource, u.platform), acked),
    traceLine(u.trace),
  );
}

/**
 * The open acknowledgement of a card: "Acknowledge" while the alert itself is open (it covers its updates too),
 * "Acknowledge update" when only updates are open. Earlier acknowledgements stay visible with their times.
 */
function ackControl(db: Firestore, user: User, alert: StoredAlert, updates: StoredUpdate[]): HTMLElement {
  const openUpdates = updates.filter((u) => u.status !== "acknowledged").map((u) => u.id);
  const alertOpen = alert.status !== "acknowledged";
  const earlier = !alertOpen ? h("p", { class: "acked" }, alert.acknowledgedAt ? `Acknowledged ${clockTime(alert.acknowledgedAt)}` : "Acknowledged") : null;
  if (!alertOpen && openUpdates.length === 0) return earlier ?? h("p", { class: "acked" }, "Acknowledged");
  const label = alertOpen ? "Acknowledge" : "Acknowledge update";
  const b = h("button", { type: "button", class: "primary ack" }, label);
  b.addEventListener("click", () => {
    b.disabled = true;
    b.textContent = "Acknowledging";
    acknowledgeCard(db, alertOpen ? alert.id : null, openUpdates, user.email ?? "").catch(() => {
      b.disabled = false;
      b.textContent = label;
    });
  });
  return h("div", { class: "ack-row" }, earlier, b);
}

/** The countdown is re-anchored only by an update that states a new ETA. */
function arrivalOf(alert: StoredAlert, updates: StoredUpdate[]): Date | null {
  const withEta = [...updates].reverse().find((u) => u.etaMinutes !== null);
  return withEta ? arrivalAt(withEta.writtenAt, withEta.etaMinutes) : arrivalAt(alert.writtenAt, alert.etaMinutes);
}

function alertCard(db: Firestore, user: User, alert: StoredAlert, updates: StoredUpdate[], isNew: boolean): HTMLElement {
  const arrival = arrivalOf(alert, updates);
  const countdown = h("p", { class: "countdown", "data-arrival": arrival?.toISOString() ?? "" });
  countdown.textContent = countdownText(arrival, new Date());
  const reviewed = alert.confirmedFlags.length + updates.reduce((n, u) => n + u.confirmedFlags.length, 0);
  const confirmed =
    reviewed > 0 ? h("p", { class: "note" }, `Medic reviewed ${reviewed} flag(s) from the check before sending.`) : null;
  const last = updates[updates.length - 1];
  const before = updates.length > 1 ? updates[updates.length - 2].fields : alert.fields;
  const open = alert.status !== "acknowledged" || updates.some((u) => u.status !== "acknowledged");
  return h(
    "article",
    { class: `card${isNew ? " arrived" : ""}${open ? "" : " done"}` },
    h(
      "header",
      {},
      h("h2", {}, alertTypeLabel(alert.alertType)),
      countdown,
    ),
    h("p", { class: "meta" }, `Unit ${alert.unitId} · ${deadZoneLine(alert)} · `, sourceBadge(alert.inferenceSource, alert.platform)),
    traceLine(alert.trace),
    ...updates.map(updateLine),
    fieldList(last ? last.fields : alert.fields, last ? { before, number: last.number } : undefined),
    confirmed,
    ackControl(db, user, alert, updates),
  );
}

/** One malformed document must never blank the whole board. */
function safeCard(db: Firestore, user: User, alert: StoredAlert, updates: StoredUpdate[], isNew: boolean): HTMLElement {
  try {
    return alertCard(db, user, alert, updates, isNew);
  } catch (err) {
    console.error(`Alert ${alert.id} could not be shown.`, err);
    return h("article", { class: "card broken" }, `An alert from unit ${String(alert.unitId)} could not be shown.`);
  }
}

function tickCountdowns(root: HTMLElement): void {
  const now = new Date();
  for (const el of root.querySelectorAll<HTMLElement>(".countdown")) {
    const iso = el.dataset.arrival;
    el.textContent = countdownText(iso ? new Date(iso) : null, now);
  }
}

function startBoard(root: HTMLElement, user: User): void {
  const { auth, db } = firebaseServices();
  const status = h("span", { class: "status" });
  const list = h("section", { class: "board-list", "aria-live": "polite" });
  root.replaceChildren(
    h(
      "header",
      { class: "topbar" },
      h("h1", {}, "Incoming alerts"),
      h("span", { class: "who" }, accountName(user)),
      status,
      signOutButton(auth),
    ),
    list,
  );
  onlineState((online) => {
    status.textContent = online ? "Live" : "No connection";
    status.className = `status ${online ? "ok" : "warn"}`;
  });
  // A card is new when its alert or one of its updates has not been seen before.
  const known = new Set<string>();
  let first = true;
  let alerts: StoredAlert[] = [];
  let updates: StoredUpdate[] = [];
  let ready = { alerts: false, updates: false };
  const render = () => {
    if (!ready.alerts || !ready.updates) return;
    if (alerts.length === 0) {
      list.replaceChildren(h("p", { class: "empty" }, "No incoming alerts."));
    } else {
      list.replaceChildren(
        ...alerts.map((a) => {
          const own = updates.filter((u) => u.alertId === a.id).sort((x, y) => x.number - y.number);
          const isNew = !first && [a.id, ...own.map((u) => u.id)].some((id) => !known.has(id));
          return safeCard(db, user, a, own, isNew);
        }),
      );
    }
    alerts.forEach((a) => known.add(a.id));
    updates.forEach((u) => known.add(u.id));
    first = false;
  };
  const failed = (err: Error) => list.replaceChildren(h("p", { class: "error" }, `The board cannot read alerts: ${err.message}`));
  watchBoardAlerts(
    db,
    (a) => {
      alerts = a;
      ready = { ...ready, alerts: true };
      render();
    },
    failed,
  );
  watchBoardUpdates(
    db,
    (u) => {
      updates = u;
      ready = { ...ready, updates: true };
      render();
    },
    failed,
  );
  setInterval(() => tickCountdowns(list), 1000);
}

const root = document.getElementById("app");
if (root) requireRole(firebaseServices().auth, "hospital", "Hospital board", root, (user) => startBoard(root, user));
