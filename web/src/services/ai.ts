// Firebase AI Logic hybrid inference for the Chrome composer.
// Before consent: on-device only. After the medic agrees to the cloud for this alert:
// prefer on-device, with the cloud model as fallback. The inference source comes from the SDK.
import type { FirebaseApp } from "firebase/app";
import {
  getAI,
  getGenerativeModel,
  GoogleAIBackend,
  InferenceMode,
  InferenceSource,
  type GenerativeModel,
} from "firebase/ai";
import aiConfig from "../../../shared/ai-config.json";

export type OnDeviceState = "available" | "downloadable" | "downloading" | "unavailable" | "unsupported";
export type Source = "on_device" | "in_cloud";

export interface Generation {
  text: string;
  source: Source;
}

interface LanguageModelGlobal {
  availability(options?: unknown): Promise<"available" | "downloadable" | "downloading" | "unavailable">;
}

const LANGUAGE_OPTIONS = {
  expectedInputs: [{ type: "text" as const, languages: ["en"] }],
  expectedOutputs: [{ type: "text" as const, languages: ["en"] }],
};

function languageModel(): LanguageModelGlobal | undefined {
  return (globalThis as unknown as { LanguageModel?: LanguageModelGlobal }).LanguageModel;
}

/** Chrome's Prompt API availability for text in English (Gemini Nano). */
export async function onDeviceState(): Promise<OnDeviceState> {
  const lm = languageModel();
  if (!lm) return "unsupported";
  try {
    return await lm.availability(LANGUAGE_OPTIONS);
  } catch {
    return "unavailable";
  }
}

export class AlertWriter {
  private readonly onDeviceOnly: GenerativeModel;
  private readonly hybrid: GenerativeModel;
  private readonly cloudOnly: GenerativeModel;

  constructor(app: FirebaseApp) {
    const ai = getAI(app, { backend: new GoogleAIBackend() });
    const shared = {
      onDeviceParams: { createOptions: LANGUAGE_OPTIONS },
      inCloudParams: { model: aiConfig.cloudModel, generationConfig: { temperature: 0 } },
    };
    this.onDeviceOnly = getGenerativeModel(ai, { mode: InferenceMode.ONLY_ON_DEVICE, ...shared });
    this.hybrid = getGenerativeModel(ai, { mode: InferenceMode.PREFER_ON_DEVICE, ...shared });
    this.cloudOnly = getGenerativeModel(ai, { mode: InferenceMode.ONLY_IN_CLOUD, ...shared });
  }

  /** "Rewrite in the cloud": the cloud model alone, after her consent. The source still comes from the SDK. */
  async writeInCloud(prompt: string): Promise<Generation> {
    const result = await this.cloudOnly.generateContent(prompt);
    return { text: result.response.text(), source: sourceOf(result.response.inferenceSource, true) };
  }

  /** Must run on a user gesture (Chrome requirement); reports download progress 0..1. */
  downloadOnDeviceModel(onProgress: (fraction: number) => void): Promise<void> {
    return this.onDeviceOnly.initializeDeviceModel(onProgress);
  }

  async write(prompt: string, cloudAllowed: boolean): Promise<Generation> {
    const model = cloudAllowed ? this.hybrid : this.onDeviceOnly;
    const result = await model.generateContent(prompt);
    return { text: result.response.text(), source: sourceOf(result.response.inferenceSource, cloudAllowed) };
  }
}

/**
 * The SDK reports the source. If it ever does not, an on-device-only call is certainly
 * on device; a hybrid call is labelled cloud, so the badge never understates cloud use.
 */
function sourceOf(reported: string | undefined, cloudAllowed: boolean): Source {
  if (reported === InferenceSource.ON_DEVICE) return "on_device";
  if (reported === InferenceSource.IN_CLOUD) return "in_cloud";
  return cloudAllowed ? "in_cloud" : "on_device";
}
