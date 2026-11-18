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
