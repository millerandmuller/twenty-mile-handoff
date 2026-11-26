// Chrome composer: the same prompt, schema and check as the iPhone app (no dictation, by design).
// Order: on-device first; the cloud only after consent and only if policy allows.
import type { User } from "firebase/auth";
import scenarios from "../../../shared/scenarios/scenarios.json";
import { checkDraft, flagId, flagMessage, usedSourceTokens, type Flag } from "../core/check";
import { markUsedWords, removeFlagged } from "../core/edit";
import {
  ALERT_TYPES,
  FIELDS,
  FORMAT_REFERENCE,
  NOT_STATED,
  alertTypeLabel,
  emptyFields,
  hasContent,
  type AlertFields,
  type FieldKey,
} from "../core/format";
import { parseAlertOutput } from "../core/parse";
import { buildPrompt, noteTooLong } from "../core/prompt";
import { etaMinutesFrom } from "../core/time";
import { AlertWriter, onDeviceState, type OnDeviceState } from "../services/ai";
import { saveAlert, watchUnitAlerts, type AlertSource, type StoredAlert } from "../services/alerts";
import { firebaseServices } from "../services/firebase";
import { watchCloudPolicy } from "../services/policy";
import { sourceBadge } from "./alert-card";
import { clockTime, h, onlineState } from "./dom";
import { accountName, requireRole, signOutButton } from "./session";

interface Draft {
  alertType: string;
  note: string;
  fields: AlertFields;
  source: AlertSource;
  confirmed: Set<string>;
}

/** A model that does not answer is treated as unavailable; the medic is never left waiting. */
const WRITE_TIMEOUT_MS = 30_000;
const NO_USABLE_ALERT = "The model returned no usable alert. Type it in the fields; it will be sent as typed.";

function withTimeout<T>(work: Promise<T>, ms: number): Promise<T> {
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error(`No answer within ${ms / 1000} s`)), ms);
    work.then(
      (v) => {
        clearTimeout(timer);
        resolve(v);
      },
      (e) => {
        clearTimeout(timer);
        reject(e);
      },
    );
  });
}

function unresolvedFlags(d: Draft): Flag[] {
  if (d.source === "manual") return [];
  return checkDraft(d.fields, alertTypeLabel(d.alertType), d.note).filter((f) => !d.confirmed.has(flagId(f)));
}

function modelStateText(state: OnDeviceState): string {
  switch (state) {
    case "available":
      return "On-device model ready";
    case "downloadable":
      return "On-device model not downloaded";
    case "downloading":
      return "On-device model downloading";
    default:
      return "No on-device model in this browser";
  }
}

function startComposer(root: HTMLElement, user: User): void {
  const { app, auth, db } = firebaseServices();
  const writer = new AlertWriter(app);
  let online = navigator.onLine;
  let cloudPolicy = true;
  let deviceState: OnDeviceState = "unsupported";
  let alertType = "stroke";
  let draft: Draft | null = null;

  // ----- header -----
  const connection = h("span", { class: "status" });
  const queued = h("span", { class: "queued", "aria-live": "polite" }, "Queued: 0");
  const modelLine = h("span", { class: "model" });
  const policyLine = h("span", { class: "policy" });
  const downloadBtn = h("button", { type: "button", class: "quiet", hidden: true }, "Download on-device model");

  // ----- compose -----
  const typeButtons = ALERT_TYPES.map((t) => {
    const b = h("button", { type: "button", class: "seg", "aria-pressed": String(t.key === alertType) }, t.label);
    b.addEventListener("click", () => {
      alertType = t.key;
      typeButtons.forEach((x, i) => x.setAttribute("aria-pressed", String(ALERT_TYPES[i].key === alertType)));
    });
    return b;
  });
  const note = h("textarea", { rows: "5", placeholder: "Type the findings in your own shorthand.", "aria-label": "Field note" });
  const writeBtn = h("button", { type: "button", class: "primary" }, "Write alert");
  const composeError = h("p", { class: "error", role: "alert" });
  const scenarioChips = scenarios.scenarios.map((s) => {
    const b = h("button", { type: "button", class: "chip" }, `${s.title} (${s.id})`);
    b.addEventListener("click", () => {
      alertType = s.alertType;
      typeButtons.forEach((x, i) => x.setAttribute("aria-pressed", String(ALERT_TYPES[i].key === alertType)));
      note.value = s.note;
    });
    return b;
  });

  // ----- review -----
  const review = h("section", { class: "review", hidden: true });
  const consent = h("dialog", { class: "consent" });
  const unitList = h("ul", { class: "unit-list" });

  root.replaceChildren(
    h(
      "header",
      { class: "topbar" },
      h("h1", {}, "Pre-arrival alert"),
      h("span", { class: "who" }, `Unit ${accountName(user)}`),
      connection,
      queued,
      signOutButton(auth),
    ),
    h("p", { class: "statusline" }, modelLine, " · ", policyLine, " ", downloadBtn),
    h(
      "section",
      { class: "compose" },
      h("div", { class: "segments", role: "group", "aria-label": "Alert type" }, ...typeButtons),
      note,
      h("p", { class: "curated" }, "Curated scenarios, no real patient: ", ...scenarioChips),
      writeBtn,
      composeError,
    ),
    review,
    h("section", {}, h("h2", {}, "Sent from this unit"), unitList),
    consent,
  );

  // ----- status wiring -----
  const refreshStatus = () => {
    connection.textContent = online ? "Online" : "No signal";
    connection.className = `status ${online ? "ok" : "warn"}`;
    modelLine.textContent = modelStateText(deviceState);
    policyLine.textContent = cloudPolicy ? "Cloud fallback asks first" : "Cloud fallback off by policy";
    downloadBtn.hidden = deviceState !== "downloadable";
  };
  const refreshDevice = async () => {
    deviceState = await onDeviceState();
    refreshStatus();
  };
  onlineState((o) => {
    online = o;
    refreshStatus();
  });
  watchCloudPolicy(app, (enabled) => {
    cloudPolicy = enabled;
    refreshStatus();
  });
  void refreshDevice();
  downloadBtn.addEventListener("click", () => {
    downloadBtn.disabled = true;
    writer
      .downloadOnDeviceModel((p) => (modelLine.textContent = `Downloading on-device model ${Math.round(p * 100)}%`))
      .then(refreshDevice)
      .catch(() => (modelLine.textContent = "The on-device model could not be downloaded"))
      .finally(() => (downloadBtn.disabled = false));
  });

  watchUnitAlerts(db, user.uid, (alerts) => {
    queued.textContent = `Queued: ${alerts.filter((a) => a.pending).length}`;
    unitList.replaceChildren(...alerts.map(unitRow));
    if (alerts.length === 0) unitList.replaceChildren(h("li", { class: "empty" }, "Nothing sent yet."));
  });

  // ----- writing -----
  const askConsent = (): Promise<boolean> =>
    new Promise((resolve) => {
      const yes = h("button", { type: "button", class: "primary" }, "Use the cloud");
      const no = h("button", { type: "button" }, "Type it myself");
      consent.replaceChildren(
        h("p", {}, "No on-device model is available. Use the cloud for this alert? No name or birth date is collected."),
        h("div", { class: "row" }, yes, no),
      );
      let answered = false;
      const done = (v: boolean) => {
        if (answered) return;
        answered = true;
        consent.close();
        resolve(v);
      };
      yes.addEventListener("click", () => done(true));
      no.addEventListener("click", () => done(false));
      // Escape closes a <dialog> with a "cancel" event: treat it as "Type it myself".
      consent.addEventListener("cancel", () => done(false), { once: true });
      consent.showModal();
    });

  const startManual = (reason: string) => {
    draft = { alertType, note: note.value, fields: emptyFields(), source: "manual", confirmed: new Set() };
    draft.fields.alert = alertTypeLabel(alertType);
    renderReview(reason);
  };

  const startReview = (text: string, source: AlertSource) => {
    const fields = parseAlertOutput(text);
    if (!hasContent(fields)) return startManual(NO_USABLE_ALERT);
    fields.alert = alertTypeLabel(alertType); // the medic picked the type; the model does not get to rename it
    draft = { alertType, note: note.value, fields, source, confirmed: new Set() };
    renderReview("");
  };

  writeBtn.addEventListener("click", async () => {
    composeError.textContent = "";
    const text = note.value.trim();
    if (!text) return void (composeError.textContent = "Type the findings first.");
    if (noteTooLong(text)) return void (composeError.textContent = "Shorten the note.");
    const prompt = buildPrompt(alertType, text);
    writeBtn.disabled = true;
    note.readOnly = true; // the check compares against exactly what the model saw
    writeBtn.textContent = deviceState === "available" ? "Writing on device" : "Writing";
    try {
      if (deviceState === "available") {
        try {
          const out = await withTimeout(writer.write(prompt, false), WRITE_TIMEOUT_MS);
          return startReview(out.text, out.source);
        } catch (err) {
          console.warn("On-device inference failed.", err);
          modelLine.textContent = "The on-device model did not answer for this alert";
        }
      }
      if (!cloudPolicy) return startManual("Cloud fallback off by policy. Type the alert in the fields; it will be sent as typed.");
      if (!online) return startManual("Type the alert in the fields; it will be sent as typed.");
      if (!(await askConsent())) return startManual("Type the alert in the fields; it will be sent as typed.");
      writeBtn.textContent = "Writing in the cloud";
      const out = await withTimeout(writer.write(prompt, true), WRITE_TIMEOUT_MS);
      startReview(out.text, out.source);
    } catch (err) {
      console.error("Alert writing failed.", err);
      startManual("The alert could not be written. Type it in the fields; it will be sent as typed.");
    } finally {
      writeBtn.disabled = false;
      note.readOnly = false;
      writeBtn.textContent = "Write alert";
    }
  });

  // ----- review rendering -----
  function renderReview(message: string): void {
    if (!draft) return;
    const d = draft;
    const notePanel = h("div", { class: "said" });
    const flagsPanel = h("div", { class: "flags", "aria-live": "polite" });
    const confirmBtn = h("button", { type: "button", class: "primary" }, "Confirm and send");

    let focused: FieldKey | null = null;
    const refreshChecks = () => {
      // With a field focused, only that field's words are marked in the note.
      const used = usedSourceTokens(focused ? { ...emptyFields(), [focused]: d.fields[focused] } : d.fields);
      notePanel.replaceChildren(
        h("h3", {}, "What you said"),
        h("p", { class: "source" }, ...markUsedWords(d.note || "(nothing typed)", used).map((w) => (w.used ? h("mark", {}, w.text) : w.text))),
      );
      const flags = unresolvedFlags(d);
      for (const [key, input] of inputs) input.classList.toggle("flagged", flags.some((f) => f.field === key));
      flagsPanel.replaceChildren(...flags.map((f) => flagRow(f)));
      confirmBtn.disabled = flags.length > 0 || !hasContent(d.fields);
    };

    const flagRow = (f: Flag): HTMLElement => {
      const label = FIELDS.find((x) => x.key === f.field)?.label ?? "";
      const message = flagMessage(f, label);
      const confirm = h("button", { type: "button", class: "quiet" }, message.confirm);
      confirm.addEventListener("click", () => {
        d.confirmed.add(flagId(f));
        refreshChecks();
      });
      const row = h("div", { class: "flag" }, h("p", {}, h("strong", {}, `${message.title} `), message.detail));
      const field = f.field;
      if (message.remove && field !== "note") {
        const remove = h("button", { type: "button" }, "Remove");
        remove.addEventListener("click", () => {
          d.fields[field] = removeFlagged(d.fields[field], f.text);
          inputs.get(field)!.value = d.fields[field] === NOT_STATED ? "" : d.fields[field];
          refreshChecks();
        });
        row.append(remove);
      }
      row.append(confirm);
      return row;
    };

    const inputs = new Map<FieldKey, HTMLTextAreaElement>();
    const fieldRows = FIELDS.map((f) => {
      const value = d.fields[f.key];
      // The rules cap each field at 500 characters; the input enforces it so the server never rejects silently.
      const input = h("textarea", { rows: "1", placeholder: "Not stated", "aria-label": f.label, maxlength: "450" });
      input.value = value === NOT_STATED ? "" : value;
      input.addEventListener("input", () => {
        d.fields[f.key] = input.value.trim() === "" ? NOT_STATED : input.value;
        refreshChecks();
      });
      input.addEventListener("focus", () => {
        focused = f.key;
        refreshChecks();
      });
      input.addEventListener("blur", () => {
        focused = null;
        refreshChecks();
      });
      inputs.set(f.key, input);
      return h("label", { class: "field" }, h("span", {}, f.label), input);
    });

    confirmBtn.addEventListener("click", () => {
      if (draft !== d || unresolvedFlags(d).length > 0 || !hasContent(d.fields)) return; // re-entry guard
      draft = null;
      saveAlert(db, {
        alertType: d.alertType,
        fields: d.fields,
        sourceText: d.note,
        inferenceSource: d.source,
        confirmedFlags: [...d.confirmed],
        etaMinutes: etaMinutesFrom(d.fields.eta),
        unitId: accountName(user),
        unitUid: user.uid,
        platform: "web",
      }, () => {
        composeError.textContent = `The ${alertTypeLabel(d.alertType)} was not accepted by the server and was not sent. Write it again.`;
      });
      note.value = "";
      review.hidden = true;
      review.replaceChildren();
    });
    const discard = h("button", { type: "button", class: "quiet" }, "Discard");
    discard.addEventListener("click", () => {
      draft = null;
      review.hidden = true;
      review.replaceChildren();
    });

    const parts: Node[] = [h("header", {}, h("h2", {}, "Draft alert, check before sending"), sourceBadge(d.source))];
    if (message) parts.push(h("p", { class: "note" }, message));
    review.replaceChildren(
      ...parts,
      h("div", { class: "split" }, notePanel, h("div", { class: "alert-edit" }, ...fieldRows)),
      h("p", { class: "reference" }, `Field order: ${FORMAT_REFERENCE}.`),
      flagsPanel,
      h("div", { class: "row" }, confirmBtn, discard),
    );
    review.hidden = false;
    refreshChecks();
  }
}

function unitRow(a: StoredAlert): HTMLElement {
  const state = a.pending
    ? "Queued"
    : a.status === "acknowledged"
      ? a.acknowledgedAt
        ? `Acknowledged ${clockTime(a.acknowledgedAt)}`
        : "Acknowledged"
      : "Sent";
  return h(
    "li",
    { class: a.pending ? "pending" : a.status },
    h("span", {}, `${alertTypeLabel(a.alertType)} · ${clockTime(a.writtenAt)}`),
    h("strong", {}, state),
  );
}

const root = document.getElementById("app");
if (root) requireRole(firebaseServices().auth, "unit", "Ambulance unit", root, (user) => startComposer(root, user));
