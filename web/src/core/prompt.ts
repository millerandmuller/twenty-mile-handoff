// Fills the shared prompt file. The same file is bundled into the iPhone app.
import template from "../../../shared/prompts/alert-prompt.txt?raw";
import { alertTypeLabel } from "./format";

/** Rough limit, well under the 4,096-token on-device ceiling on iOS (the brief caps prompt + input at 1,500). */
export const MAX_NOTE_CHARS = 1500;

export function buildPrompt(alertTypeKey: string, note: string): string {
  return template
    .replace("{{ALERT_TYPE}}", () => alertTypeLabel(alertTypeKey))
    .replace("{{NOTE}}", () => note.trim()); // a function: "$&" in a note stays literal
}

export function noteTooLong(note: string): boolean {
  return note.trim().length > MAX_NOTE_CHARS;
}
