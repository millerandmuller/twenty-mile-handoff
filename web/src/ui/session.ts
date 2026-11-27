// Sign-in for demo accounts. The role comes from the account's email pattern,
// the same pattern the Firestore rules enforce.
import { onAuthStateChanged, signInWithEmailAndPassword, signOut, type Auth, type User } from "firebase/auth";
import aiConfig from "../../../shared/ai-config.json";
import { h } from "./dom";

export type Role = "unit" | "hospital";

const PATTERNS: Record<Role, RegExp> = {
  unit: new RegExp(aiConfig.accounts.unitEmailPattern),
  hospital: new RegExp(aiConfig.accounts.hospitalEmailPattern),
};

export function hasRole(user: User, role: Role): boolean {
  return PATTERNS[role].test(user.email ?? "");
}

/** "unit-medic-12@..." gives "medic-12". */
export function accountName(user: User): string {
  return (user.email ?? "").split("@")[0].replace(/^(unit|ed)-/, "");
}

function signInForm(auth: Auth, role: Role, title: string): HTMLElement {
  const email = h("input", { type: "email", name: "email", autocomplete: "username", required: true });
  const password = h("input", { type: "password", name: "password", autocomplete: "current-password", required: true });
  const error = h("p", { class: "error", role: "alert" });
  const submit = h("button", { type: "submit", class: "primary" }, "Sign in");
  const form = h(
    "form",
    { class: "signin" },
    h("h1", {}, title),
    h("label", {}, "Email", email),
    h("label", {}, "Password", password),
    submit,
    error,
  );
  form.addEventListener("submit", async (e) => {
    e.preventDefault();
    error.textContent = "";
    submit.disabled = true;
    try {
      const cred = await signInWithEmailAndPassword(auth, email.value.trim(), password.value);
      if (!hasRole(cred.user, role)) {
        await signOut(auth);
        error.textContent = role === "unit" ? "This account is not an ambulance unit." : "This account is not a hospital account.";
      }
    } catch (e) {
      // Only a credential error says "wrong"; any other failure names its code so it can be fixed.
      const code = (e as { code?: string }).code ?? "unknown";
      const wrong = ["auth/invalid-credential", "auth/wrong-password", "auth/user-not-found", "auth/invalid-email"].includes(code);
      error.textContent = !navigator.onLine
        ? "Sign in needs a network once. Connect and try again."
        : wrong
          ? "Email or password is wrong."
          : `Sign in failed (${code}).`;
    } finally {
      submit.disabled = false;
    }
  });
  return form;
}

/** Renders the sign-in form until a user with the role is signed in, then calls onUser. */
export function requireRole(auth: Auth, role: Role, title: string, root: HTMLElement, onUser: (user: User) => void): void {
  let started = false;
  onAuthStateChanged(auth, (user) => {
    if (user && hasRole(user, role)) {
      if (!started) {
        started = true;
        onUser(user);
      }
      return;
    }
    started = false;
    root.replaceChildren(signInForm(auth, role, title));
  });
}

export function signOutButton(auth: Auth): HTMLElement {
  const b = h("button", { type: "button", class: "quiet" }, "Sign out");
  b.addEventListener("click", () => signOut(auth).then(() => location.reload()));
  return b;
}
