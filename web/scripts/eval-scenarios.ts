// Runs the curated scenarios through the cloud model with the shared prompt,
// then parses and checks each answer. Usage:
//   EVAL_EMAIL=... EVAL_PASSWORD=... EVAL_APPCHECK_DEBUG_TOKEN=... npx vite-node scripts/eval-scenarios.ts
// Cloud only: Node has no on-device model. It tests the prompt, parser and check, not the badge.
// App Check is enforced on AI Logic, so the harness exchanges the registered localhost debug
// token (EVAL_APPCHECK_DEBUG_TOKEN, from web/.env.local, never committed) for a real App Check token.

async function exchangeDebugToken(debugToken: string): Promise<{ token: string; expireTimeMillis: number }> {
  const url =
    `https://firebaseappcheck.googleapis.com/v1/projects/${firebaseConfig.projectId}/apps/${firebaseConfig.appId}` +
    `:exchangeDebugToken?key=${firebaseConfig.apiKey}`;
  const res = await fetch(url, { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ debugToken }) });
  if (!res.ok) throw new Error(`App Check debug token exchange failed: ${res.status} ${await res.text()}`);
  const body = (await res.json()) as { token: string; ttl: string };
  return { token: body.token, expireTimeMillis: Date.now() + parseFloat(body.ttl) * 1000 };
}
import { initializeApp } from "firebase/app";
import { CustomProvider, initializeAppCheck } from "firebase/app-check";
import { getAI, getGenerativeModel, GoogleAIBackend } from "firebase/ai";
import { getAuth, signInWithEmailAndPassword } from "firebase/auth";
import aiConfig from "../../shared/ai-config.json";
import scenarios from "../../shared/scenarios/scenarios.json";
import { checkAlert, sourceText } from "../src/core/check";
import { FIELDS, alertTypeLabel } from "../src/core/format";
import { parseAlertOutput } from "../src/core/parse";
import { buildPrompt } from "../src/core/prompt";
import { firebaseConfig } from "../src/config/firebase-config";

async function main(): Promise<void> {
  const email = process.env.EVAL_EMAIL;
  const password = process.env.EVAL_PASSWORD;
  const debugToken = process.env.EVAL_APPCHECK_DEBUG_TOKEN;
  if (!email || !password || !debugToken) throw new Error("Set EVAL_EMAIL, EVAL_PASSWORD and EVAL_APPCHECK_DEBUG_TOKEN.");
  const app = initializeApp(firebaseConfig);
  initializeAppCheck(app, { provider: new CustomProvider({ getToken: () => exchangeDebugToken(debugToken) }) });
  await signInWithEmailAndPassword(getAuth(app), email, password);
  const model = getGenerativeModel(getAI(app, { backend: new GoogleAIBackend() }), {
    model: aiConfig.cloudModel,
    generationConfig: { temperature: 0 },
  });
  let totalFlags = 0;
  for (const s of scenarios.scenarios) {
    const result = await model.generateContent(buildPrompt(s.alertType, s.note));
    const fields = parseAlertOutput(result.response.text());
    const flags = checkAlert(fields, sourceText(alertTypeLabel(s.alertType), s.note));
    totalFlags += flags.length;
    console.log(`\n=== ${s.id} ${s.title} (${result.response.usageMetadata?.totalTokenCount ?? "?"} tokens)`);
    for (const f of FIELDS) console.log(`${f.label.padEnd(20)} ${fields[f.key]}`);
    console.log(flags.length ? `FLAGS: ${flags.map((f) => `${f.field}:${f.kind}:${f.text}`).join(", ")}` : "FLAGS: none");
  }
  console.log(`\nTotal flags: ${totalFlags}`);
  process.exit(0);
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
