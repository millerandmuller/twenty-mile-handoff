// Remote Config policy: the service can switch the cloud fallback off for all devices.
import type { FirebaseApp } from "firebase/app";
import {
  activate,
  fetchAndActivate,
  getRemoteConfig,
  getValue,
  onConfigUpdate,
  type RemoteConfig,
} from "firebase/remote-config";
import aiConfig from "../../../shared/ai-config.json";

const KEY = aiConfig.remoteConfig.cloudFallbackKey;

function cloudFallbackEnabled(rc: RemoteConfig): boolean {
  return getValue(rc, KEY).asBoolean();
}

/**
 * Calls onChange with the current policy now and again whenever it changes.
 * Offline, the last fetched value (or the default) stays in force.
 */
export function watchCloudPolicy(app: FirebaseApp, onChange: (enabled: boolean) => void): void {
  const rc = getRemoteConfig(app);
  rc.settings.minimumFetchIntervalMillis = 60_000;
  rc.defaultConfig = { [KEY]: aiConfig.remoteConfig.cloudFallbackDefault };
  onChange(cloudFallbackEnabled(rc));
  fetchAndActivate(rc)
    .then(() => onChange(cloudFallbackEnabled(rc)))
    .catch((err) => console.warn("Remote Config fetch failed; keeping the last value.", err));
  onConfigUpdate(rc, {
    next: () => {
      activate(rc).then(() => onChange(cloudFallbackEnabled(rc)));
    },
    error: (err) => console.warn("Remote Config real-time updates unavailable.", err),
    complete: () => undefined,
  });
}
