// End-to-end handoff against the live project: the unit writes, the hospital reads
// and acknowledges, the unit sees the acknowledgement. Also probes two rules.
// Usage: UNIT_EMAIL=... UNIT_PASSWORD=... ED_EMAIL=... ED_PASSWORD=... npx vite-node scripts/smoke-handoff.ts
import { deleteApp, initializeApp, type FirebaseApp } from "firebase/app";
import { getAuth, signInWithEmailAndPassword } from "firebase/auth";
import { doc, getDoc, getFirestore, updateDoc, addDoc, collection, serverTimestamp, Timestamp } from "firebase/firestore";
import scenarios from "../../shared/scenarios/scenarios.json";
import { firebaseConfig } from "../src/config/firebase-config";
import { emptyFields } from "../src/core/format";
import { acknowledge, saveAlert } from "../src/services/alerts";

function env(name: string): string {
  const v = process.env[name];
  if (!v) throw new Error(`Set ${name}.`);
  return v;
}

async function signedIn(name: string, email: string, password: string): Promise<{ app: FirebaseApp; uid: string }> {
  const app = initializeApp(firebaseConfig, name);
  const cred = await signInWithEmailAndPassword(getAuth(app), email, password);
  return { app, uid: cred.user.uid };
}

async function expectDenied(label: string, op: () => Promise<unknown>): Promise<void> {
  try {
    await op();
    throw new Error(`RULE HOLE: ${label} was allowed`);
  } catch (err) {
    const code = (err as { code?: string }).code;
    if (code !== "permission-denied") throw err;
    console.log(`ok   denied: ${label}`);
  }
}

async function waitFor<T>(label: string, read: () => Promise<T | null>, ms = 15000): Promise<T> {
  const until = Date.now() + ms;
  while (Date.now() < until) {
    const v = await read();
    if (v !== null) return v;
    await new Promise((r) => setTimeout(r, 500));
  }
  throw new Error(`Timed out: ${label}`);
}

async function main(): Promise<void> {
  const unit = await signedIn("unit", env("UNIT_EMAIL"), env("UNIT_PASSWORD"));
  const ed = await signedIn("ed", env("ED_EMAIL"), env("ED_PASSWORD"));
  const unitDb = getFirestore(unit.app);
  const edDb = getFirestore(ed.app);
  const s = scenarios.scenarios[0];

  const fields = { ...emptyFields(), alert: "Stroke alert", eta: "35 min", ageSex: "70s, female" };
  const before = Date.now();
  saveAlert(unitDb, {
    alertType: s.alertType, fields, sourceText: s.note, inferenceSource: "manual", confirmedFlags: [],
    etaMinutes: 35, unitId: "smoke-test", unitUid: unit.uid, platform: "web",
  });
  console.log("ok   unit wrote an alert");

  // The hospital finds it (poll the newest doc the unit wrote, via a direct query on the unit side for its id).
  const { getDocs, query, where, orderBy, limit } = await import("firebase/firestore");
  const id = await waitFor("alert reaches the server", async () => {
    const snap = await getDocs(query(collection(unitDb, "alerts"), where("unitUid", "==", unit.uid), orderBy("writtenAt", "desc"), limit(1)));
    const d = snap.docs[0];
    return d && !d.metadata.hasPendingWrites && d.data().writtenAt.toMillis() >= before - 5000 ? d.id : null;
  });
  const seen = await getDoc(doc(edDb, "alerts", id));
  if (!seen.exists()) throw new Error("hospital cannot read the alert");
  console.log(`ok   hospital reads alert ${id} (received ${seen.data().receivedAt?.toDate().toISOString()})`);

  await expectDenied("unit acknowledges its own alert", () =>
    updateDoc(doc(unitDb, "alerts", id), { status: "acknowledged", acknowledgedAt: serverTimestamp(), acknowledgedBy: "x" }),
  );
  await expectDenied("hospital creates an alert", () =>
    addDoc(collection(edDb, "alerts"), { ...fields, unitUid: ed.uid }),
  );
  await expectDenied("hospital rewrites alert fields", () => updateDoc(doc(edDb, "alerts", id), { "fields.eta": "5 min" }));

  const valid = {
    alertType: "stroke", fields, sourceText: "probe", inferenceSource: "manual", confirmedFlags: [],
    etaMinutes: 35, unitId: "smoke-test", unitUid: unit.uid, platform: "web",
    receivedAt: serverTimestamp(), status: "sent", acknowledgedAt: null,
  };
  await expectDenied("unit writes an alert dated in the future", () =>
    addDoc(collection(unitDb, "alerts"), { ...valid, writtenAt: Timestamp.fromMillis(Date.now() + 3600_000) }),
  );
  await expectDenied("unit writes an absurd ETA", () =>
    addDoc(collection(unitDb, "alerts"), { ...valid, writtenAt: Timestamp.now(), etaMinutes: 99999999999999 }),
  );
  await expectDenied("hospital acknowledges in someone else's name", () =>
    updateDoc(doc(edDb, "alerts", id), { status: "acknowledged", acknowledgedAt: serverTimestamp(), acknowledgedBy: "someone@else" }),
  );

  await acknowledge(edDb, id, env("ED_EMAIL"));
  const acked = await waitFor("unit sees acknowledgement", async () => {
    const d = await getDoc(doc(unitDb, "alerts", id));
    return d.data()?.status === "acknowledged" ? d.data() : null;
  });
  console.log(`ok   unit sees "Acknowledged ${acked.acknowledgedAt.toDate().toISOString()}"`);
  await expectDenied("hospital acknowledges a second time (would move the time)", () => acknowledge(edDb, id, env("ED_EMAIL")));

  await Promise.all([deleteApp(unit.app), deleteApp(ed.app)]);
  console.log("SMOKE PASS");
  process.exit(0);
}

main().catch((err) => {
  console.error("SMOKE FAIL", err);
  process.exit(1);
});
