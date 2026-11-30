// Firestore access for alerts. The composer writes; the board listens and acknowledges.
// Offline writes stay in Firestore's local cache as pending writes: that IS the queue.
import {
  collection,
  doc,
  limit,
  onSnapshot,
  orderBy,
  query,
  serverTimestamp,
  setDoc,
  Timestamp,
  updateDoc,
  where,
  writeBatch,
  type Firestore,
  type QueryDocumentSnapshot,
} from "firebase/firestore";
import aiConfig from "../../../shared/ai-config.json";
import type { AlertFields } from "../core/format";

export type AlertSource = "on_device" | "in_cloud" | "manual";

export interface NewAlert {
  alertType: string;
  fields: AlertFields;
  sourceText: string;
  inferenceSource: AlertSource;
  confirmedFlags: string[];
  etaMinutes: number | null;
  unitId: string;
  unitUid: string;
  platform: "web" | "ios";
  /** The measured trace line under the model badge; absent when typed by hand. */
  trace?: string;
}

export interface StoredAlert extends NewAlert {
  id: string;
  writtenAt: Date;
  receivedAt: Date | null;
  status: "sent" | "acknowledged";
  acknowledgedAt: Date | null;
  pending: boolean;
}

const COLLECTION = aiConfig.collection;
const UPDATES = aiConfig.updateCollection;

/** An update to an alert: its own document, linked by alertId. `fields` is the whole alert after it. */
export interface StoredUpdate {
  id: string;
  alertId: string;
  number: number;
  fields: AlertFields;
  sourceText: string;
  inferenceSource: AlertSource;
  confirmedFlags: string[];
  /** The ETA stated in this update; null when it left the ETA as it was. */
  etaMinutes: number | null;
  platform: "web" | "ios";
  trace?: string;
  writtenAt: Date;
  receivedAt: Date | null;
  status: "sent" | "acknowledged";
  acknowledgedAt: Date | null;
}

/** A write the server refused: its document, when it was written, and why. */
export interface Refusal {
  documentId: string;
  writtenAt: Date;
  /** Firestore's error code, e.g. "permission-denied". */
  code: string;
}

function write(db: Firestore, name: string, data: object, onRejected: (refusal: Refusal) => void): void {
  const ref = doc(collection(db, name));
  const writtenAt = Timestamp.now();
  // Not awaited on purpose: offline, the promise resolves only after the server confirms.
  setDoc(ref, { ...data, writtenAt, receivedAt: serverTimestamp(), status: "sent", acknowledgedAt: null }).catch((err) => {
    console.error(`Write to ${name} rejected by the server.`, err);
    onRejected({ documentId: ref.id, writtenAt: writtenAt.toDate(), code: (err as { code?: string }).code ?? "unknown" });
  });
}

/** onRejected fires if the server refuses the write (it may be long after, once the signal returns). */
export function saveAlert(db: Firestore, alert: NewAlert, onRejected: (refusal: Refusal) => void = () => undefined): void {
  write(db, COLLECTION, alert, onRejected);
}

function toDate(value: unknown): Date | null {
  return value instanceof Timestamp ? value.toDate() : null;
}

function fromSnapshot(snap: QueryDocumentSnapshot): StoredAlert {
  const d = snap.data({ serverTimestamps: "none" });
  return {
    id: snap.id,
    alertType: d.alertType,
    fields: d.fields,
    sourceText: d.sourceText,
    inferenceSource: d.inferenceSource,
    confirmedFlags: d.confirmedFlags ?? [],
    etaMinutes: d.etaMinutes ?? null,
    unitId: d.unitId,
    unitUid: d.unitUid,
    platform: d.platform,
    trace: typeof d.trace === "string" ? d.trace : undefined,
    writtenAt: toDate(d.writtenAt) ?? new Date(),
    receivedAt: toDate(d.receivedAt),
    status: d.status,
    acknowledgedAt: toDate(d.acknowledgedAt),
    pending: snap.metadata.hasPendingWrites,
  };
}

/** The unit's own alerts, including pending (queued) ones. */
export function watchUnitAlerts(db: Firestore, unitUid: string, onChange: (alerts: StoredAlert[]) => void): () => void {
  const q = query(collection(db, COLLECTION), where("unitUid", "==", unitUid), orderBy("writtenAt", "desc"), limit(20));
  return onSnapshot(q, { includeMetadataChanges: true }, (s) => onChange(s.docs.map(fromSnapshot)));
}

function updateFromSnapshot(snap: QueryDocumentSnapshot): StoredUpdate {
  const d = snap.data({ serverTimestamps: "none" });
  return {
    id: snap.id,
    alertId: d.alertId,
    number: d.number,
    fields: d.fields,
    sourceText: d.sourceText,
    inferenceSource: d.inferenceSource,
    confirmedFlags: d.confirmedFlags ?? [],
    etaMinutes: d.etaMinutes ?? null,
    platform: d.platform,
    trace: typeof d.trace === "string" ? d.trace : undefined,
    writtenAt: toDate(d.writtenAt) ?? new Date(),
    receivedAt: toDate(d.receivedAt),
    status: d.status,
    acknowledgedAt: toDate(d.acknowledgedAt),
  };
}

export interface NewUpdate extends NewAlert {
  alertId: string;
  number: number;
}

/** An update is its own document, linked to the alert; the board composes the card. Queues like an alert. */
export function saveUpdate(db: Firestore, update: NewUpdate, onRejected: (refusal: Refusal) => void = () => undefined): void {
  write(db, UPDATES, update, onRejected);
}

export interface UnitUpdate extends StoredUpdate {
  pending: boolean;
}

/** The unit's own updates, including pending ones, oldest first. One filter, so no composite index. */
export function watchUnitUpdates(db: Firestore, unitUid: string, onChange: (updates: UnitUpdate[]) => void): () => void {
  const q = query(collection(db, UPDATES), where("unitUid", "==", unitUid));
  return onSnapshot(
    q,
    { includeMetadataChanges: true },
    (s) => onChange(s.docs.map((d) => ({ ...updateFromSnapshot(d), pending: d.metadata.hasPendingWrites })).sort((a, b) => a.number - b.number)),
    (err) => console.error("Update listener failed.", err),
  );
}

/** All updates written in the last 12 hours, oldest first. */
export function watchBoardUpdates(
  db: Firestore,
  onChange: (updates: StoredUpdate[]) => void,
  onError: (err: Error) => void,
): () => void {
  const since = Timestamp.fromMillis(Date.now() - 12 * 3600_000);
  const q = query(collection(db, UPDATES), where("writtenAt", ">=", since), orderBy("writtenAt", "asc"), limit(200));
  return onSnapshot(q, (s) => onChange(s.docs.map(updateFromSnapshot)), onError);
}

/**
 * One tap acknowledges everything open on the card: the alert if it is still open, and every open update.
 * Earlier acknowledgements stay as they were.
 */
export function acknowledgeCard(db: Firestore, alertId: string | null, updateIds: string[], byEmail: string): Promise<void> {
  const batch = writeBatch(db);
  const ack = { status: "acknowledged", acknowledgedAt: serverTimestamp(), acknowledgedBy: byEmail };
  if (alertId) batch.update(doc(db, COLLECTION, alertId), ack);
  for (const id of updateIds) batch.update(doc(db, UPDATES, id), ack);
  return batch.commit();
}

/** All alerts written in the last 12 hours, newest first. */
export function watchBoardAlerts(
  db: Firestore,
  onChange: (alerts: StoredAlert[]) => void,
  onError: (err: Error) => void,
): () => void {
  const since = Timestamp.fromMillis(Date.now() - 12 * 3600_000);
  const q = query(collection(db, COLLECTION), where("writtenAt", ">=", since), orderBy("writtenAt", "desc"), limit(50));
  return onSnapshot(q, (s) => onChange(s.docs.map(fromSnapshot)), onError);
}

export function acknowledge(db: Firestore, alertId: string, byEmail: string): Promise<void> {
  return updateDoc(doc(db, COLLECTION, alertId), {
    status: "acknowledged",
    acknowledgedAt: serverTimestamp(),
    acknowledgedBy: byEmail,
  });
}
