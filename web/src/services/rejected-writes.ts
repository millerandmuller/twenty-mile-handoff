// Development builds only: keeps what the server refused, so the cause can be read afterwards
// (browser console: localStorage.getItem("rejectedWrites")). The caller guards this with import.meta.env.DEV,
// so a production build contains neither the call nor this module's code.
const KEY = "rejectedWrites";
const KEEP = 20;

export function keepRejectedWrite(record: object): void {
  try {
    const before: unknown = JSON.parse(localStorage.getItem(KEY) ?? "[]");
    localStorage.setItem(KEY, JSON.stringify([...(Array.isArray(before) ? before : []), record].slice(-KEEP)));
  } catch (err) {
    console.warn("The refused write could not be saved.", err);
  }
}
