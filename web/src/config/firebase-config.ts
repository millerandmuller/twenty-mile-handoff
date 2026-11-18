// Firebase web config. These values identify the project and are public by design;
// access is enforced by Firestore rules, Authentication and App Check.
export const firebaseConfig = {
  apiKey: "AIzaSyAVuxGVodtZp3cnSKWnxgYxuU1BLAUJnYk",
  authDomain: "twenty-mile-handoff.firebaseapp.com",
  projectId: "twenty-mile-handoff",
  storageBucket: "twenty-mile-handoff.firebasestorage.app",
  messagingSenderId: "776421452822",
  appId: "1:776421452822:web:34510c5b57b46f77135937",
};

// reCAPTCHA Enterprise site key for App Check on the hosted app (set at build time).
export const recaptchaSiteKey: string | undefined = import.meta.env.VITE_RECAPTCHA_SITE_KEY;
