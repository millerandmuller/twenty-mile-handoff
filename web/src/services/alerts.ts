// Firestore access for alerts. The composer writes; the board listens and acknowledges.
// Offline writes stay in Firestore's local cache as pending writes: that IS the queue.
import {
  addDoc,
  collection,
  doc,
  limit,
  onSnapshot,
  orderBy,
  query,
  serverTimestamp,
  Timestamp,
  updateDoc,
  where,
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

/** onRejected fires if the server refuses the write (it may be long after, once the signal returns). */
export function saveAlert(db: Firestore, alert: NewAlert, onRejected: (err: Error) => void = () => undefined): void {
  // Not awaited on purpose: offline, the promise resolves only after the server confirms.
  addDoc(collection(db, COLLECTION), {
    ...alert,
    writtenAt: Timestamp.now(),
    receivedAt: serverTimestamp(),
    status: "sent",
    acknowledgedAt: null,
  }).catch((err) => {
    console.error("Alert write rejected by the server.", err);
    onRejected(err);
  });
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
