// Hospital board: live incoming alerts, arrival countdown, "Acknowledged".
// No AI runs here (dealbreaker): the board only shows what the medic confirmed.
import type { User } from "firebase/auth";
import type { Firestore } from "firebase/firestore";
import { alertTypeLabel } from "../core/format";
import { arrivalAt, countdownText, minutesWithoutSignal } from "../core/time";
import { acknowledge, watchBoardAlerts, type StoredAlert } from "../services/alerts";
import { firebaseServices } from "../services/firebase";
import { fieldList, sourceBadge } from "./alert-card";
import { clockTime, h, onlineState } from "./dom";
import { accountName, requireRole, signOutButton } from "./session";

function deadZoneLine(alert: StoredAlert): string {
  const written = `Written ${clockTime(alert.writtenAt)}`;
  if (!alert.receivedAt) return written;
  const received = `received ${clockTime(alert.receivedAt)}`;
  return minutesWithoutSignal(alert.writtenAt, alert.receivedAt) >= 1 ? `${written} without signal, ${received}` : `${written}, ${received}`;
}

function ackControl(db: Firestore, user: User, alert: StoredAlert): HTMLElement {
  if (alert.status === "acknowledged") {
    return h("p", { class: "acked" }, alert.acknowledgedAt ? `Acknowledged ${clockTime(alert.acknowledgedAt)}` : "Acknowledged");
  }
  const b = h("button", { type: "button", class: "primary ack" }, "Acknowledge");
  b.addEventListener("click", () => {
    b.disabled = true;
    b.textContent = "Acknowledging";
    acknowledge(db, alert.id, user.email ?? "").catch(() => {
      b.disabled = false;
      b.textContent = "Acknowledge";
    });
  });
  return b;
}

function alertCard(db: Firestore, user: User, alert: StoredAlert, isNew: boolean): HTMLElement {
  const arrival = arrivalAt(alert.writtenAt, alert.etaMinutes);
  const countdown = h("p", { class: "countdown", "data-arrival": arrival?.toISOString() ?? "" });
  countdown.textContent = countdownText(arrival, new Date());
  const confirmed =
    alert.confirmedFlags.length > 0
      ? h("p", { class: "note" }, `Medic reviewed ${alert.confirmedFlags.length} flag(s) from the check before sending.`)
      : null;
  return h(
    "article",
    { class: `card${isNew ? " arrived" : ""}${alert.status === "acknowledged" ? " done" : ""}` },
    h(
      "header",
      {},
      h("h2", {}, alertTypeLabel(alert.alertType)),
      countdown,
    ),
    h("p", { class: "meta" }, `Unit ${alert.unitId} · ${deadZoneLine(alert)} · `, sourceBadge(alert.inferenceSource)),
    fieldList(alert.fields),
    confirmed,
    ackControl(db, user, alert),
  );
}

/** One malformed document must never blank the whole board. */
function safeCard(db: Firestore, user: User, alert: StoredAlert, isNew: boolean): HTMLElement {
  try {
    return alertCard(db, user, alert, isNew);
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
  const known = new Set<string>();
  let first = true;
  watchBoardAlerts(
    db,
    (alerts) => {
      if (alerts.length === 0) {
        list.replaceChildren(h("p", { class: "empty" }, "No incoming alerts."));
      } else {
        list.replaceChildren(...alerts.map((a) => safeCard(db, user, a, !first && !known.has(a.id))));
      }
      alerts.forEach((a) => known.add(a.id));
      first = false;
    },
    (err) => list.replaceChildren(h("p", { class: "error" }, `The board cannot read alerts: ${err.message}`)),
  );
  setInterval(() => tickCountdowns(list), 1000);
}

const root = document.getElementById("app");
if (root) requireRole(firebaseServices().auth, "hospital", "Hospital board", root, (user) => startBoard(root, user));
