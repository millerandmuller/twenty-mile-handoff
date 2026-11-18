// The alert format, loaded from the shared file both clients bundle.
import formatJson from "../../../shared/alert-format.json";

export type FieldKey =
  | "eta"
  | "alert"
  | "ageSex"
  | "chiefComplaint"
  | "presentCondition"
  | "vitalSigns"
  | "ecg"
  | "history"
  | "testsTreatment"
  | "trend";

export type AlertFields = Record<FieldKey, string>;

export interface FieldSpec {
  key: FieldKey;
  label: string;
  hint: string;
}

export interface AlertTypeSpec {
  key: string;
  label: string;
}

export const FIELDS: readonly FieldSpec[] = formatJson.fields as FieldSpec[];
export const ALERT_TYPES: readonly AlertTypeSpec[] = formatJson.alertTypes;
export const NOT_STATED: string = formatJson.notStated;
export const FORMAT_REFERENCE: string = formatJson.reference;

export function alertTypeLabel(key: string): string {
  return ALERT_TYPES.find((t) => t.key === key)?.label ?? "Other";
}

export function emptyFields(): AlertFields {
  const fields = {} as AlertFields;
  for (const f of FIELDS) fields[f.key] = NOT_STATED;
  return fields;
}

/** True when the alert says anything beyond its type: a draft with only "not stated" cannot be sent. */
export function hasContent(fields: AlertFields): boolean {
  return FIELDS.some((f) => f.key !== "alert" && saysSomething(fields[f.key]));
}

function saysSomething(value: string): boolean {
  const v = value.trim().toLowerCase();
  return v !== NOT_STATED && v !== "" && /[\p{L}\p{N}]/u.test(v);
}
