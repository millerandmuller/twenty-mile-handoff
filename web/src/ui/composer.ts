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
import {
  likelyCauses,
  limitViolations,
  rejectedRecord,
  rejectionText,
  violationText,
  type LimitViolation,
  type LinkedAlert,
  type RejectedKind,
} from "../core/limits";
import { parseAlertOutput } from "../core/parse";
import { changedFields, checkUpdate, etaChange, mergeUpdate, vitalChanges } from "../core/update";
import { cloudErrorKind, traceText, type TraceStep } from "../core/trace";
import aiConfig from "../../../shared/ai-config.json";
import { buildPrompt, noteTooLong } from "../core/prompt";
import { canUpdate, etaMinutesFrom } from "../core/time";
import { AlertWriter, onDeviceState, type OnDeviceState } from "../services/ai";
import { saveAlert, saveUpdate, watchUnitAlerts, watchUnitUpdates, type AlertSource, type NewAlert, type Refusal, type StoredAlert, type UnitUpdate } from "../services/alerts";
import { firebaseServices } from "../services/firebase";
import { watchCloudPolicy } from "../services/policy";
import { keepRejectedWrite } from "../services/rejected-writes";
import { sourceBadge, traceLine } from "./alert-card";
import { clockTime, h, onlineState } from "./dom";
import { rideElement } from "./ride-line";
import { accountName, requireRole, signOutButton } from "./session";

/** The alert an update is for: what it says now and everything she said for it so far. */
interface UpdateTarget {
  alertId: string;
  alertType: string;
  writtenAt: Date;
  /** The first alert is 1; its first update is 2. */
  number: number;
  base: AlertFields;
  notes: string[];
}

/** For an update, `fields` is the whole alert after the update and `note` only what she typed this time. */
interface Draft {
  alertType: string;
  note: string;
  fields: AlertFields;
  source: AlertSource;
  confirmed: Set<string>;
  update: UpdateTarget | null;
  /** Each model run for this draft, measured: where, how long, how many flags. */
  trace: TraceStep[];
  /** Why the cloud did not write this draft; shown in red under the badge. Set once, then no second offer. */
  cloudError?: string;
}

/** The words for a failed cloud call, by kind. */
function cloudErrorText(err: unknown): string {
  const kind = cloudErrorKind(String(err));
  return kind === "quota" ? TEXTS.cloudUnavailable : kind === "refused" ? TEXTS.cloudRefused : TEXTS.cloudFailed;
}

const TEXTS = aiConfig.texts;

const MANUAL = "Type the alert in the fields; it will be sent as typed.";
const UPDATE_MANUAL = 'Type the changed values into the fields; the update will say "Typed by medic".';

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
  const label = alertTypeLabel(d.alertType);
  // An update: both of her notes together, nothing in the alert she never said, nothing of the update left out.
  const flags = d.update ? checkUpdate(d.fields, label, d.update.notes, d.note) : checkDraft(d.fields, label, d.note);
  return flags.filter((f) => !d.confirmed.has(flagId(f)));
}

/** An update that changes nothing in the alert is not sent. */
function canSend(d: Draft): boolean {
  return (
    unresolvedFlags(d).length === 0 &&
    limitViolations(d.fields, d.note).length === 0 &&
    hasContent(d.fields) &&
    (!d.update || changedFields(d.update.base, d.fields).length > 0)
  );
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
  let updating: UpdateTarget | null = null;
  let unitAlerts: StoredAlert[] = [];
  let unitUpdates: UnitUpdate[] = [];
  /** Re-renders the open review's cloud offer when signal or policy change. */
  let refreshOffer: () => void = () => undefined;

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
  // Writes the server refused, one entry each, until she dismisses it.
  const refusals = h("div", { class: "refusals", role: "alert" });
  const refusedIds = new Set<string>();
  const typeSegments = h("div", { class: "segments", role: "group", "aria-label": "Alert type" }, ...typeButtons);
  const banner = h("div", { class: "update-banner", hidden: true });
  const curated = h("p", { class: "curated" });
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
      banner,
      typeSegments,
      note,
      curated,
      writeBtn,
      composeError,
      refusals,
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
    // The rule, in the same words as the README.
    policyLine.textContent = cloudPolicy ? TEXTS.cloudRule : TEXTS.policyOff;
    downloadBtn.hidden = deviceState !== "downloadable";
  };
  const refreshDevice = async () => {
    deviceState = await onDeviceState();
    refreshStatus();
  };
  onlineState((o) => {
    online = o;
    refreshStatus();
    refreshOffer();
  });
  watchCloudPolicy(app, (enabled) => {
    cloudPolicy = enabled;
    refreshStatus();
    refreshOffer();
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

  // ----- updates -----
  const updatesOf = (a: StoredAlert) => unitUpdates.filter((u) => u.alertId === a.id);
  const renderUnit = () => {
    queued.textContent = `Queued: ${unitAlerts.filter((a) => a.pending).length + unitUpdates.filter((u) => u.pending).length}`;
    if (unitAlerts.length === 0) return unitList.replaceChildren(h("li", { class: "empty" }, "Nothing sent yet."));
    const now = new Date();
    unitList.replaceChildren(
      ...unitAlerts.map((a) => {
        // "Update" only while the stated arrival has not passed (shared rule).
        if (!canUpdate(a, updatesOf(a), now)) return unitRow(a, updatesOf(a), null);
        const button = h("button", { type: "button", disabled: updating?.alertId === a.id }, "Update");
        button.addEventListener("click", () => startUpdate(a));
        return unitRow(a, updatesOf(a), button);
      }),
    );
  };
  setInterval(renderUnit, 30_000);
  const renderCompose = () => {
    typeSegments.hidden = updating !== null;
    writeBtn.textContent = updating ? "Write update" : "Write alert";
    note.placeholder = updating ? "Type only what changed." : "Type the findings in your own shorthand.";
    if (!updating) {
      banner.hidden = true;
      curated.replaceChildren("Curated scenarios, no real patient: ", ...scenarioChips);
      return;
    }
    const u = updating;
    const typeIt = h("button", { type: "button" }, "Type it myself");
    typeIt.addEventListener("click", () => {
      composeError.textContent = "";
      startManual(MANUAL);
    });
    const cancel = h("button", { type: "button", class: "quiet" }, "Cancel update");
    cancel.addEventListener("click", () => {
      updating = null;
      note.value = "";
      renderCompose();
      renderUnit();
    });
    banner.replaceChildren(
      h("p", {}, h("strong", {}, `Update ${u.number} to ${alertTypeLabel(u.alertType)}, written ${clockTime(u.writtenAt)}`)),
      h("p", { class: "note" }, "Type only what changed."),
      h("div", { class: "row" }, typeIt, cancel),
    );
    banner.hidden = false;
    // Curated updates belong to the scenario whose note her first alert carries.
    const chips = scenarios.scenarios
      .filter((s) => s.note === u.notes[0])
      .flatMap((s) => s.updates ?? [])
      .map((x) => {
        const b = h("button", { type: "button", class: "chip" }, `${x.title} (${x.id})`);
        b.addEventListener("click", () => (note.value = x.note));
        return b;
      });
    curated.replaceChildren(...(chips.length ? ["Curated update, no real patient: ", ...chips] : []));
  };
  const startUpdate = (a: StoredAlert) => {
    const own = updatesOf(a);
    updating = {
      alertId: a.id,
      alertType: a.alertType,
      writtenAt: a.writtenAt,
      number: own.length + 2,
      base: own.length ? own[own.length - 1].fields : a.fields,
      notes: [a.sourceText, ...own.map((u) => u.sourceText)],
    };
    alertType = a.alertType;
    note.value = "";
    composeError.textContent = "";
    renderCompose();
    renderUnit();
    note.focus();
  };
  renderCompose();

  watchUnitAlerts(db, user.uid, (alerts) => {
    unitAlerts = alerts;
    renderUnit();
  });
  watchUnitUpdates(db, user.uid, (updates) => {
    unitUpdates = updates;
    renderUnit();
  });

  // ----- refused writes -----
  const reportRefusal = (kind: RejectedKind, written: NewAlert & { alertId?: string; number?: number }, r: Refusal) => {
    const refusedAt = new Date();
    refusedIds.add(r.documentId);
    const linked = written.alertId;
    const alert = unitAlerts.find((a) => a.id === linked);
    const linkedAlert: LinkedAlert | null = !linked
      ? null
      : refusedIds.has(linked)
        ? "rejected"
        : !alert
          ? "missing"
          : alert.pending
            ? "queued"
            : "listed";
    const dismiss = h("button", { type: "button", class: "quiet" }, "Dismiss");
    const entry = h(
      "div",
      { class: "refusal" },
      h(
        "p",
        { class: "error" },
        rejectionText({
          kind,
          type: alertTypeLabel(written.alertType),
          number: written.number ?? null,
          written: clockTime(r.writtenAt),
          refused: clockTime(refusedAt),
          code: r.code,
        }),
      ),
    );
    // Development server only; removed from every production build.
    if (import.meta.env.DEV) {
      const unitMatches = auth.currentUser?.uid === written.unitUid;
      const causes = likelyCauses({
        code: r.code,
        fields: written.fields,
        note: written.sourceText,
        trace: written.trace ?? null,
        number: written.number ?? null,
        etaMinutes: written.etaMinutes,
        ageSeconds: (refusedAt.getTime() - r.writtenAt.getTime()) / 1000,
        unitMatches,
        linkedAlert,
      });
      keepRejectedWrite(
        rejectedRecord(written, {
          kind, documentId: r.documentId, writtenAt: r.writtenAt, refusedAt, errorCode: r.code, unitMatches, linkedAlert, likelyCauses: causes,
        }),
      );
      entry.append(...causes.map((c) => h("p", { class: "note" }, `Likely: ${c}`)));
    }
    dismiss.addEventListener("click", () => entry.remove());
    entry.append(dismiss);
    refusals.append(entry);
  };

  // ----- writing -----
  const askConsent = (
    text = "No on-device model is available. Use the cloud for this alert? No name or birth date is collected.",
    noLabel = "Type it myself",
  ): Promise<boolean> =>
    new Promise((resolve) => {
      const yes = h("button", { type: "button", class: "primary" }, "Use the cloud");
      const no = h("button", { type: "button" }, noLabel);
      consent.replaceChildren(
        h("p", {}, text),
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
    // An update typed by hand starts from the alert as it stands; she changes the values.
    const fields = updating ? { ...updating.base } : emptyFields();
    draft = { alertType, note: note.value, fields, source: "manual", confirmed: new Set(), update: updating, trace: [] };
    draft.fields.alert = alertTypeLabel(alertType);
    renderReview(updating ? reason.replace(MANUAL, UPDATE_MANUAL) : reason);
  };

  const startReview = (text: string, source: AlertSource, ms: number) => {
    let fields = parseAlertOutput(text);
    if (!hasContent(fields)) return startManual(NO_USABLE_ALERT);
    // An update: the model wrote only what changed into the ten lines; the code merges it.
    if (updating) fields = mergeUpdate(updating.base, fields);
    fields.alert = alertTypeLabel(alertType); // the medic picked the type; the model does not get to rename it
    const d: Draft = { alertType, note: note.value, fields, source, confirmed: new Set(), update: updating, trace: [] };
    d.trace = [{ source, ms, flags: unresolvedFlags(d).length }];
    draft = d;
    renderReview("");
  };

  writeBtn.addEventListener("click", async () => {
    composeError.textContent = "";
    const text = note.value.trim();
    if (!text) return void (composeError.textContent = updating ? "Type what changed first." : "Type the findings first.");
    if (noteTooLong(text)) return void (composeError.textContent = "Shorten the note.");
    const prompt = buildPrompt(alertType, text);
    writeBtn.disabled = true;
    note.readOnly = true; // the check compares against exactly what the model saw
    writeBtn.textContent = deviceState === "available" ? "Writing on device" : "Writing";
    try {
      if (deviceState === "available") {
        try {
          const started = performance.now();
          const out = await withTimeout(writer.write(prompt, false), WRITE_TIMEOUT_MS);
          return startReview(out.text, out.source, Math.round(performance.now() - started));
        } catch (err) {
          console.warn("On-device inference failed.", err);
          modelLine.textContent = "The on-device model did not answer for this alert";
        }
      }
      if (!cloudPolicy) return startManual("Cloud fallback off by policy. Type the alert in the fields; it will be sent as typed.");
      if (!online) return startManual("Type the alert in the fields; it will be sent as typed.");
      if (!(await askConsent())) return startManual("Type the alert in the fields; it will be sent as typed.");
      writeBtn.textContent = "Writing in the cloud";
      const started = performance.now();
      const out = await withTimeout(writer.write(prompt, true), WRITE_TIMEOUT_MS);
      startReview(out.text, out.source, Math.round(performance.now() - started));
    } catch (err) {
      console.error("Alert writing failed.", err);
      const kind = cloudErrorKind(String(err));
      const why =
        kind === "quota" ? "The cloud is not available right now." : kind === "refused" ? "The cloud refused this device (App Check)." : "The alert could not be written.";
      startManual(`${why} Type it in the fields; it will be sent as typed.`);
    } finally {
      writeBtn.disabled = false;
      note.readOnly = false;
      writeBtn.textContent = updating ? "Write update" : "Write alert";
    }
  });

  // ----- review rendering -----
  function renderReview(message: string): void {
    if (!draft) return;
    const d = draft;
    const notePanel = h("div", { class: "said" });
    const offer = h("div", { class: "offer" });
    // Directly under the badge, in red, so it is visible without scrolling.
    const rewriteMessage = h("p", { class: "error cloud-error", role: "alert" }, d.cloudError ?? "");
    // "Rewrite in the cloud": only for an on-device draft the check flags, with signal, if policy allows, once.
    const renderOffer = () => {
      const cloudDone = d.trace.some((s) => s.source === "in_cloud");
      // The model's own draft was flagged; values she typed in herself do not bring the offer.
      const modelFlagged = d.trace.some((s) => s.source === "on_device" && s.flags > 0);
      const show = d.source === "on_device" && online && cloudPolicy && !cloudDone && !d.cloudError && modelFlagged && unresolvedFlags(d).length > 0;
      if (!show) return void offer.replaceChildren();
      const b = h("button", { type: "button" }, TEXTS.rewriteButton);
      b.addEventListener("click", () => void rewrite(b));
      offer.replaceChildren(b);
    };
    const rewrite = async (b: HTMLButtonElement) => {
      if (!(await askConsent(TEXTS.rewriteConsent, "Keep the flags"))) return;
      if (draft !== d) return;
      b.disabled = true;
      b.textContent = "Writing in the cloud";
      rewriteMessage.textContent = "";
      const started = performance.now();
      try {
        const out = await withTimeout(writer.writeInCloud(buildPrompt(d.alertType, d.note.trim())), WRITE_TIMEOUT_MS);
        const ms = Math.round(performance.now() - started);
        let fields = parseAlertOutput(out.text);
        if (!hasContent(fields)) throw new Error("no usable alert");
        if (d.update) fields = mergeUpdate(d.update.base, fields);
        fields.alert = alertTypeLabel(d.alertType);
        if (draft !== d) return;
        const next: Draft = { ...d, fields, source: out.source, confirmed: new Set(), trace: [] };
        next.trace = [...d.trace, { source: out.source, ms, flags: unresolvedFlags(next).length }];
        draft = next;
        renderReview("");
      } catch (err) {
        console.error("Cloud rewrite failed.", err);
        // The on-device draft and its flags stay; she resolves them by hand.
        d.cloudError = cloudErrorText(err);
        rewriteMessage.textContent = d.cloudError;
        renderOffer();
      }
    };
    refreshOffer = renderOffer;
    const changesPanel = h("div", { class: "changes" });
    const flagsPanel = h("div", { class: "flags", "aria-live": "polite" });
    const confirmBtn = h("button", { type: "button", class: "primary" }, "Confirm and send");

    let focused: FieldKey | null = null;
    const refreshChecks = () => {
      // With a field focused, only that field's words are marked in the note.
      const used = usedSourceTokens(focused ? { ...emptyFields(), [focused]: d.fields[focused] } : d.fields);
      // An update typed by hand has no note: no empty "What you typed" box.
      notePanel.hidden = d.update !== null && d.note.trim() === "";
      notePanel.replaceChildren(
        h("h3", {}, d.update ? "What you typed in this update" : "What you said"),
        h("p", { class: "source" }, ...markUsedWords(d.note || "(nothing typed)", used).map((w) => (w.used ? h("mark", {}, w.text) : w.text))),
      );
      const flags = unresolvedFlags(d);
      const over = limitViolations(d.fields, d.note);
      for (const [key, input] of inputs) input.classList.toggle("flagged", [...flags, ...over].some((f) => f.field === key));
      flagsPanel.replaceChildren(...over.map(limitRow), ...flags.map((f) => flagRow(f)));
      confirmBtn.disabled = !canSend(d);
      renderOffer();
      if (d.update) {
        // What the update changes: vital signs by label ("GCS 14 → 11"), the other fields by name.
        const changed = changedFields(d.update.base, d.fields);
        const vitals = vitalChanges(d.update.base.vitalSigns, d.fields.vitalSigns).filter((i) => i.changed).map((i) => i.text);
        const eta = etaChange(d.update.base.eta, d.fields.eta);
        const others = FIELDS.filter(
          (f) => changed.includes(f.key) && (f.key !== "vitalSigns" || vitals.length === 0) && (f.key !== "eta" || !eta),
        ).map((f) => `${f.label}: ${d.fields[f.key]}`);
        const lines = [...(eta ? [`ETA ${eta}`] : []), ...vitals, ...others];
        changesPanel.replaceChildren(
          h("h3", {}, "Changes in this update"),
          ...(lines.length ? lines.map((l) => h("p", {}, l)) : [h("p", {}, "This update changes nothing in the alert.")]),
        );
      }
    };

    // Too long for the server: nothing to confirm, only to shorten.
    const limitRow = (v: LimitViolation): HTMLElement =>
      h("div", { class: "flag" }, h("p", {}, h("strong", {}, violationText(v, FIELDS.find((x) => x.key === v.field)?.label ?? ""))));

    const flagRow = (f: Flag): HTMLElement => {
      const label = FIELDS.find((x) => x.key === f.field)?.label ?? "";
      // A flagged term is quoted as it stands in the field ("12-lead", not "ecg").
      const message = flagMessage(f, label, f.field === "note" ? undefined : d.fields[f.field]);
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
      if (draft !== d || !canSend(d)) return; // re-entry guard
      draft = null;
      const alert = {
        alertType: d.alertType,
        fields: d.fields,
        sourceText: d.note,
        inferenceSource: d.source,
        confirmedFlags: [...d.confirmed],
        etaMinutes: etaMinutesFrom(d.fields.eta),
        unitId: accountName(user),
        unitUid: user.uid,
        platform: "web" as const,
        ...(d.source === "manual" ? {} : { trace: traceText(d.trace) }),
      };
      if (d.update) {
        // The countdown moves only if this update states a new ETA.
        const etaChanged = changedFields(d.update.base, d.fields).includes("eta");
        const update = { ...alert, etaMinutes: etaChanged ? etaMinutesFrom(d.fields.eta) : null, alertId: d.update.alertId, number: d.update.number };
        saveUpdate(db, update, (r) => reportRefusal("update", update, r));
        updating = null;
        renderCompose();
        renderUnit();
      } else {
        saveAlert(db, alert, (r) => reportRefusal("alert", alert, r));
      }
      note.value = "";
      review.hidden = true;
      review.replaceChildren();
      (document.activeElement as HTMLElement | null)?.blur(); // the keyboard closes on send
    });
    const discard = h("button", { type: "button", class: "quiet" }, "Discard");
    discard.addEventListener("click", () => {
      draft = null;
      review.hidden = true;
      review.replaceChildren();
    });

    const title = d.update ? `Update ${d.update.number}, check before sending` : "Draft alert, check before sending";
    const parts: Node[] = [h("header", {}, h("h2", {}, title), sourceBadge(d.source, "web")), rewriteMessage];
    const trace = d.source === "manual" ? null : traceLine(traceText(d.trace));
    if (trace) parts.push(trace);
    parts.push(offer);
    if (message) parts.push(h("p", { class: "note" }, message));
    review.replaceChildren(
      ...parts,
      h("div", { class: "split" }, h("div", {}, notePanel, d.update ? changesPanel : null), h("div", { class: "alert-edit" }, ...fieldRows)),
      h("p", { class: "reference" }, `Field order: ${FORMAT_REFERENCE}.`),
      flagsPanel,
      h("div", { class: "row" }, confirmBtn, discard),
    );
    review.hidden = false;
    refreshChecks();
  }
}

function stateText(pending: boolean, status: string, acknowledgedAt: Date | null): string {
  if (pending) return "Queued";
  if (status === "acknowledged") return acknowledgedAt ? `Acknowledged ${clockTime(acknowledgedAt)}` : "Acknowledged";
  return "Sent";
}

/** One alert with its updates below it, and one action while it can still be updated: "Update". */
function unitRow(a: StoredAlert, updates: UnitUpdate[], update: HTMLElement | null): HTMLElement {
  return h(
    "li",
    { class: a.pending ? "pending" : a.status },
    h("span", {}, `${alertTypeLabel(a.alertType)} · ${clockTime(a.writtenAt)}`),
    h("strong", {}, stateText(a.pending, a.status, a.acknowledgedAt)),
    ...updates.map((u) =>
      h(
        "span",
        { class: "update-state" },
        `Update ${u.number} · ${clockTime(u.writtenAt)} · `,
        h("strong", {}, u.pending || u.status === "acknowledged" ? stateText(u.pending, u.status, u.acknowledgedAt) : "Update not yet acknowledged"),
      ),
    ),
    rideElement(a, updates, new Date(), true),
    update,
  );
}

const root = document.getElementById("app");
if (root) requireRole(firebaseServices().auth, "unit", "Ambulance unit", root, (user) => startComposer(root, user));
