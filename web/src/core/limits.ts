// The length limits of firestore.rules, checked before sending, and the words for a write the server
// refused. Pure; mirrors ios/HandoffCore/Sources/HandoffCore/Limits.swift. Vectors: shared/limit-tests.json.
import { FIELDS, type AlertFields, type FieldKey } from "./format";

/** The rules' size() limits. String length here counts UTF-16 units, as the rules emulator does. */
export const FIELD_MAX = 500;
export const NOTE_MAX = 4000;
const TRACE_MAX = 200;

export interface LimitViolation {
  field: FieldKey | "note";
  length: number;
  max: number;
}

/** The fields and the note that the server would refuse, fields in protocol order. */
export function limitViolations(fields: AlertFields, note: string): LimitViolation[] {
  const over: LimitViolation[] = FIELDS.map((f) => ({ field: f.key, length: fields[f.key]?.length ?? 0, max: FIELD_MAX }));
  over.push({ field: "note", length: note.length, max: NOTE_MAX });
  return over.filter((v) => v.length > v.max);
}

export function violationText(v: LimitViolation, fieldLabel: string): string {
  return v.field === "note"
    ? `Your note has ${v.length} characters; the server accepts ${v.max}. Discard this draft and write a shorter note.`
    : `${fieldLabel} has ${v.length} characters; the server accepts ${v.max}. Shorten it.`;
}

export type RejectedKind = "alert" | "update";
/** Where the alert of a refused update stands on this device. */
export type LinkedAlert = "listed" | "queued" | "rejected" | "missing";

export function rejectionText(r: { kind: RejectedKind; type: string; number: number | null; written: string; refused: string; code: string }): string {
  // The type labels read "Stroke alert"; only "Other" lacks the word.
  const name = r.type.endsWith(" alert") ? r.type : `${r.type} alert`;
  const what = r.kind === "update" ? `Update ${r.number} to the ${name}` : `The ${name}`;
  return `${what}, written ${r.written}, was not accepted by the server at ${r.refused} (${r.code}) and was not sent. Write it again.`;
}

export interface RefusedWrite {
  code: string;
  fields: AlertFields;
  note: string;
  trace: string | null;
  /** Updates only. */
  number: number | null;
  etaMinutes: number | null;
  /** Seconds from writing to the server's answer, both on this device's clock. */
  ageSeconds: number;
  unitMatches: boolean;
  linkedAlert: LinkedAlert | null;
}

/** Which conditions of the rules this write probably violated, as far as the device can tell. */
export function likelyCauses(w: RefusedWrite): string[] {
  const causes: string[] = [];
  if (w.code !== "permission-denied") causes.push(`The server answered ${w.code}, which is not a refusal by the rules.`);
  const missing = FIELDS.map((f) => f.key).filter((k) => w.fields[k] === undefined);
  if (missing.length) causes.push(`The alert is missing the fields: ${[...missing].sort().join(", ")}.`);
  for (const v of limitViolations(w.fields, w.note)) causes.push(`${v.field} has ${v.length} characters, the limit is ${v.max}.`);
  if (w.trace !== null && w.trace.length > TRACE_MAX) causes.push(`The trace line has ${w.trace.length} characters, the limit is ${TRACE_MAX}.`);
  if (w.ageSeconds > 24 * 3600) causes.push("It was written more than 24 hours before the server answered.");
  if (!w.unitMatches) causes.push("It was written for another unit than the one signed in.");
  if (w.number !== null && (w.number < 2 || w.number > 50)) causes.push(`The update number ${w.number} is outside 2 to 50.`);
  if (w.etaMinutes !== null && (w.etaMinutes < 0 || w.etaMinutes > 600)) causes.push(`The ETA of ${w.etaMinutes} minutes is outside 0 to 600.`);
  if (w.linkedAlert === "rejected") causes.push("The alert this update belongs to was refused too.");
  if (w.linkedAlert === "missing") causes.push("The alert this update belongs to is not in this device's list.");
  if (w.linkedAlert === "queued") causes.push("The alert this update belongs to is still waiting to be sent.");
  return causes.length
    ? causes
    : ["None of the conditions this device can check is violated. It cannot check: the alert on the server, its clock against the server's, App Check and the deployed rules."];
}

export interface RejectedOutcome {
  kind: RejectedKind;
  documentId: string;
  writtenAt: Date;
  refusedAt: Date;
  errorCode: string;
  unitMatches: boolean;
  linkedAlert: LinkedAlert | null;
  likelyCauses: string[];
}

/**
 * What a development build saves about a refused write. This list is everything that is saved: what the app
 * wrote, without the account's user id, plus the error's code. No error text, no token, no credential.
 */
export function rejectedRecord(
  w: {
    alertType: string; fields: AlertFields; sourceText: string; inferenceSource: string; confirmedFlags: string[];
    etaMinutes: number | null; unitId: string; trace?: string; alertId?: string; number?: number;
  },
  o: RejectedOutcome,
) {
  return {
    kind: o.kind,
    documentId: o.documentId,
    alertId: w.alertId ?? null,
    number: w.number ?? null,
    alertType: w.alertType,
    fields: w.fields,
    sourceText: w.sourceText,
    inferenceSource: w.inferenceSource,
    confirmedFlags: w.confirmedFlags,
    etaMinutes: w.etaMinutes,
    unitId: w.unitId,
    trace: w.trace ?? null,
    writtenAt: o.writtenAt.toISOString(),
    refusedAt: o.refusedAt.toISOString(),
    errorCode: o.errorCode,
    unitMatches: o.unitMatches,
    linkedAlert: o.linkedAlert,
    likelyCauses: o.likelyCauses,
  };
}
