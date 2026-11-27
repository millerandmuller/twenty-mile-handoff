// Development only. Runs the curated scenarios through Gemini Nano in Chrome with the shared prompt,
// through the same Firebase AI Logic call the composer makes (on-device only, never the cloud).
// Open http://localhost:5173/measure.html?runs=5&label=nano with "npm run dev" running; the page
// shows the raw outputs as JSON in the format scripts/score-outputs.ts reads (also on window.measure).
// &scenarios=<url> measures another scenario file of the same shape; &template=<url> another prompt file
// (for a before/after comparison). &mode=cloud measures the cloud model alone (development only):
// same model name and generation config as the composer's hybrid call, App Check as in the app
// (the debug token comes from .env.local). If the model still has to be
// downloaded, the page shows a button for it (Chrome wants a click) and measures when it is ready.
import { initializeApp } from "firebase/app";
import { getAI, getGenerativeModel, GoogleAIBackend, InferenceMode } from "firebase/ai";
import aiConfig from "../../shared/ai-config.json";
import scenarioFile from "../../shared/scenarios/scenarios.json";
import { firebaseConfig } from "../src/config/firebase-config";
import { alertTypeLabel } from "../src/core/format";
import { buildPrompt } from "../src/core/prompt";
import { AlertWriter, onDeviceState } from "../src/services/ai";
import { firebaseServices } from "../src/services/firebase";

interface Row {
  out: string;
  ms: number;
  source?: string;
  base?: string;
  error?: string;
}

async function main(): Promise<void> {
  const params = new URLSearchParams(location.search);
  const runs = Number(params.get("runs") ?? "5");
  const label = params.get("label") ?? "nano";
  const log = document.getElementById("log")!;
  const results: Record<string, Row[]> = {};
  const state = { done: false, deviceState: await onDeviceState(), results };
  (window as unknown as { measure: typeof state }).measure = state;
  if (params.get("mode") === "cloud") return measureCloud(params, runs, label, log, state);
  const writer = new AlertWriter(initializeApp(firebaseConfig));
  if (state.deviceState === "downloadable" || state.deviceState === "downloading") {
    const button = document.createElement("button");
    button.textContent = "Download the on-device model";
    document.body.prepend(button);
    await new Promise<void>((resolve) => button.addEventListener("click", () => resolve(), { once: true }));
    button.remove();
    await writer.downloadOnDeviceModel((p) => (log.textContent = `Downloading on-device model ${Math.round(p * 100)}%`));
    state.deviceState = await onDeviceState();
  }
  if (state.deviceState !== "available") {
    log.textContent = `On-device model: ${state.deviceState}. Nothing measured.`;
    state.done = true;
    return;
  }
  const url = params.get("scenarios");
  const scenarios: typeof scenarioFile.scenarios = url ? (await (await fetch(url)).json()).scenarios : scenarioFile.scenarios;
  const templateUrl = params.get("template");
  const template = templateUrl ? await (await fetch(templateUrl)).text() : null;
  const prompt = (alertType: string, note: string) =>
    template
      ? template.replace("{{ALERT_TYPE}}", () => alertTypeLabel(alertType)).replace("{{NOTE}}", () => note.trim())
      : buildPrompt(alertType, note);
  // &updates=only: per run, the scenario's alert and then each curated update, both on the device.
  // The row holds the update's answer ("out") and the alert's answer it follows ("base"), as on the iPhone.
  if (params.get("updates") === "only") {
    for (const s of scenarios) {
      for (const u of (s as { updates?: { id: string; note: string }[] }).updates ?? []) {
        const rows = (results[`${label}:${u.id}`] = [] as Row[]);
        for (let i = 0; i < runs; i++) {
          try {
            const base = await writer.write(prompt(s.alertType, s.note), false);
            const started = performance.now();
            const g = await writer.write(prompt(s.alertType, u.note), false);
            rows.push({ out: g.text, base: base.text, source: g.source, ms: Math.round(performance.now() - started) });
          } catch (err) {
            rows.push({ out: "", error: String(err), ms: 0 });
          }
          log.textContent = `${u.id} run ${i + 1} of ${runs}`;
        }
      }
    }
    state.done = true;
    log.textContent = JSON.stringify(results, null, 1);
    return;
  }
  for (const s of scenarios) {
    const rows = (results[`${label}:${s.id}`] = [] as Row[]);
    for (let i = 0; i < runs; i++) {
      const started = performance.now();
      try {
        const g = await writer.write(prompt(s.alertType, s.note), false);
        rows.push({ out: g.text, source: g.source, ms: Math.round(performance.now() - started) });
      } catch (err) {
        rows.push({ out: "", error: String(err), ms: Math.round(performance.now() - started) });
      }
      log.textContent = `${s.id} run ${i + 1} of ${runs}`;
    }
  }
  state.done = true;
  log.textContent = JSON.stringify(results, null, 1);
}

/** The cloud model alone, through Firebase AI Logic with App Check started as in the app. */
async function measureCloud(
  params: URLSearchParams,
  runs: number,
  label: string,
  log: HTMLElement,
  state: { done: boolean; results: Record<string, Row[]> },
): Promise<void> {
  const ai = getAI(firebaseServices().app, { backend: new GoogleAIBackend() });
  const model = getGenerativeModel(ai, {
    mode: InferenceMode.ONLY_IN_CLOUD,
    inCloudParams: { model: aiConfig.cloudModel, generationConfig: { temperature: 0 } },
  });
  const url = params.get("scenarios");
  const scenarios: typeof scenarioFile.scenarios = url ? (await (await fetch(url)).json()).scenarios : scenarioFile.scenarios;
  for (const s of scenarios) {
    const rows = (state.results[`${label}:${s.id}`] = [] as Row[]);
    for (let i = 0; i < runs; i++) {
      const started = performance.now();
      try {
        const r = (await model.generateContent(buildPrompt(s.alertType, s.note))).response;
        rows.push({ out: r.text(), source: r.inferenceSource, ms: Math.round(performance.now() - started) });
      } catch (err) {
        rows.push({ out: "", error: String(err), ms: Math.round(performance.now() - started) });
      }
      log.textContent = `${s.id} run ${i + 1} of ${runs}`;
      // &pause=<ms>: the free tier allows 15 cloud requests per minute.
      await new Promise((r) => setTimeout(r, Number(params.get("pause") ?? "4500")));
    }
  }
  state.done = true;
  log.textContent = JSON.stringify(state.results, null, 1);
}

void main();
