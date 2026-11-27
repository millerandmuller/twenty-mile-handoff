// Firebase initialization shared by the board and the composer.
import { initializeApp, type FirebaseApp } from "firebase/app";
import { initializeAppCheck, ReCaptchaEnterpriseProvider } from "firebase/app-check";
import { getAuth, type Auth } from "firebase/auth";
import {
  initializeFirestore,
  persistentLocalCache,
  persistentMultipleTabManager,
  type Firestore,
} from "firebase/firestore";
import { firebaseConfig, recaptchaSiteKey } from "../config/firebase-config";

export interface FirebaseServices {
  app: FirebaseApp;
  auth: Auth;
  db: Firestore;
}

declare global {
  // Read by the App Check SDK; see the App Check debug provider docs.
  // eslint-disable-next-line no-var
  var FIREBASE_APPCHECK_DEBUG_TOKEN: boolean | string | undefined;
}

function isLocalhost(): boolean {
  return ["localhost", "127.0.0.1"].includes(location.hostname);
}

function startAppCheck(app: FirebaseApp): void {
  // Development server only: a debug token registered in the console stands in for attestation.
  // The fixed token comes from .env.local and is never committed. import.meta.env.DEV is replaced by
  // false at build time, so this branch and the token value are removed from every production build.
  if (import.meta.env.DEV && isLocalhost()) {
    globalThis.FIREBASE_APPCHECK_DEBUG_TOKEN = import.meta.env.VITE_APPCHECK_DEBUG_TOKEN ?? true;
  }
  if (!recaptchaSiteKey && !isLocalhost()) {
    console.warn("App Check: no reCAPTCHA Enterprise site key configured for this host.");
    return;
  }
  // With the debug token set, the SDK replaces this provider with its debug provider.
  initializeAppCheck(app, {
    provider: new ReCaptchaEnterpriseProvider(recaptchaSiteKey ?? "debug-only"),
    isTokenAutoRefreshEnabled: true,
  });
}

let services: FirebaseServices | undefined;

export function firebaseServices(): FirebaseServices {
  if (services) return services;
  const app = initializeApp(firebaseConfig);
  startAppCheck(app);
  const db = initializeFirestore(app, {
    // Offline persistence: alerts written in the dead zone survive a reload and sync on reconnect.
    localCache: persistentLocalCache({ tabManager: persistentMultipleTabManager() }),
  });
  services = { app, auth: getAuth(app), db };
  return services;
}
