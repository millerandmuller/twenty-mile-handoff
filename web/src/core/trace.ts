// Which model wrote an alert, and the trace line of measured values under its badge.
// Pure; mirrored in ios/HandoffCore/Sources/HandoffCore/Trace.swift. Vectors: shared/trace-tests.json.

export type TraceSource = "on_device" | "in_cloud" | "manual";
export type Platform = "web" | "ios";

/** One model run for a draft: where it ran (as the SDK reported), how long it took, how many flags the check raised. */
export interface TraceStep {
  source: TraceSource;
  ms: number;
  flags: number;
}

/** The badge text, from the source the SDK reported: the on-device model depends on the platform. */
export function modelLabel(source: TraceSource, platform: Platform): string {
  if (source === "manual") return "Typed by medic";
  if (source === "in_cloud") return "Cloud, Gemini";
  return platform === "ios" ? "On device, Apple" : "On device, Gemini Nano";
}

/** "On device 2.4 s, 2 flags. Cloud 1.1 s, 0 flags." Measured values only; empty without a model run. */
export function traceText(steps: TraceStep[]): string {
  const runs = steps.filter((s) => s.source !== "manual");
  return runs
    .map((s) => `${s.source === "in_cloud" ? "Cloud" : "On device"} ${(s.ms / 1000).toFixed(1)} s, ${s.flags} ${s.flags === 1 ? "flag" : "flags"}.`)
    .join(" ");
}

export type CloudErrorKind = "quota" | "refused" | "failed";

/**
 * The kind of a cloud error, from the SDK's error text on either platform: "quota" for HTTP 429,
 * "refused" for 401 or 403 (App Check or the API refused this client), "failed" for anything else.
 */
export function cloudErrorKind(text: string): CloudErrorKind {
  if (/\b429\b|resource[_ ]?exhausted|quota/i.test(text)) return "quota";
  if (/\b40[13]\b|app check|unauthenticated|permission[_ ]denied/i.test(text)) return "refused";
  return "failed";
}
