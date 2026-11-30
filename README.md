# Twenty Mile Handoff

The hospital alert gets written during the dead zone and sends itself when the signal comes back.

A rural paramedic dictates or types what she sees while the ambulance has no signal. The iPhone writes the hospital pre-arrival alert **on the device**, in the field order a published state protocol lists, and queues it. When the signal returns, the alert appears on the receiving hospital's board in Chrome with an arrival countdown. The nurse taps "Acknowledge", and the medic sees it.

- **Hosted board and Chrome composer:** https://twenty-mile-handoff.web.app (board) · https://twenty-mile-handoff.web.app/compose (composer)
- **License:** Apache 2.0

> Scenarios are curated; there is no real patient. The product has had no clinical validation, and no ambulance service has tested it. The field order follows one state's published protocol (Vermont Statewide EMS Protocols 2025, policy 8.3).

## Why hybrid inference

The dead zone is working time. Without signal only the device can write, so the alert is written on the phone. Her note leaves the phone only with her consent. The model's task is short and structured: turn a note of a few hundred characters into ten labelled lines.

The rule, in the words the app shows under its status: "Without signal, the alert is always written on this device. With signal, if the check flags the on-device draft, the app offers to rewrite it in the cloud and asks first." The offer reads "Rewrite in the cloud", and the question before it: "The check flagged the on-device draft. Use the cloud for this alert? No name or birth date is collected." The cloud's answer goes through the same check; if it is flagged too, the flags stay and she resolves them by hand. If the cloud refuses (for example the quota), the app says "The cloud is not available right now. The flags stay; resolve them by hand." With the Remote Config switch off, the app shows "Cloud fallback off by policy" and never offers the cloud. Under the model badge a trace line shows only measured values, for example "On device 2.2 s, 2 flags. Cloud 0.9 s, 0 flags.", and the board shows the same line with the alert.

| Principle | What the product does |
|---|---|
| Only what she said | The model restructures her words and adds nothing. A deterministic check flags every number and listed clinical term in the alert that is not in her input, a "no" or "unknown" she did not say, a field that holds only a label, and a vital sign without its label or outside Vital signs. Sending is blocked until she removes it or confirms it. |
| Everything she said | The same check runs the other way: a number or listed term from her note that is in no field is shown in her own words ("glucose 112" is not in the alert), and sending is blocked until she types it in or decides to leave it out. |
| The dead zone is working time | On-device is the primary model. Firestore offline persistence keeps written alerts as pending writes: "Queued: 1" is Firestore's own pending-write state, and the alert sends itself on reconnect. |
| No identifiers, by design | There is no field for name, birth date or address. The alert carries an age band and sex. |
| Every alert shows which model wrote it | The badge names it ("On device, Apple", "On device, Gemini Nano", "Cloud, Gemini", "Typed by medic") from the source the SDK reports (`response.inferenceSource` on web, `rawResponse.modelVersion` on iOS). |

## Updates from the dead zone

A transport is not one message. After the first alert the medic taps "Update" and says only what changed. The model does the same job as before, with the same prompt: it writes her new words into the ten lines. Everything else is computed, not generated: the app merges the update into the alert (ETA and Trend are replaced; in Vital signs a new value replaces the one with the same label, so a new GCS replaces the GCS; other fields keep what she said before and add what she says now), and the check runs against both of her notes together (nothing in the alert that is in neither note, nothing of the update left out). The update is its own Firestore document linked to the alert and queues like an alert. The board shows the same card, never a second one: a changed vital sign reads "GCS 14 → 11", each update has a line with the time it was written and the time it was received, and the countdown moves only if the update states a new ETA. The board says nothing about what a change means. Merge, change display and check are shared rules with shared vectors (`shared/update-tests.json`).

Each card, on the board and on the phone, carries the ride as one thin line: from the time the alert was written to the stated arrival. A dot for written, a hatched stretch until the server received it, dots for received and acknowledged, the same for each update, and a marker for now moving toward the arrival. Only stored times are drawn, and nothing is estimated. The stretch says "not sent for 12 min", never "no signal for 12 min": the phone knows when it wrote and the server knows when it received, but neither knows the coverage in between. Under a minute it says "sent at once". Shared vectors: `shared/ride-tests.json`.

The curated scenario T-01 has one curated update, "GCS now 11, SBP 190, vomited once, ETA 15 min", written 20 minutes after the first alert. Its wording and the course of the values are not sourced; the product shows her numbers and says nothing about what they mean.

## What runs where

| Step | iPhone (SwiftUI) | Chrome (TypeScript) |
|---|---|---|
| Dictation | Apple on-device speech recognition (`requiresOnDeviceRecognition`). This is speech-to-text, not generative inference. | none (typed input) |
| Writing the alert | **Firebase AI Logic**: Apple Foundation Models on device (`systemModel`). If the check flags that draft, with signal and her consent: Gemini in the cloud (`geminiModel`). Without an on-device model: `HybridModel` with Gemini as secondary, after consent | **Firebase AI Logic**: Gemini Nano on device (`ONLY_ON_DEVICE`). If the check flags that draft, with signal and her consent: Gemini in the cloud (`ONLY_IN_CLOUD`). Without an on-device model: `PREFER_ON_DEVICE` after consent |
| Badge and trace | "On device, Apple" or "Cloud, Gemini", from `rawResponse.modelVersion`; the trace line under it | "On device, Gemini Nano" or "Cloud, Gemini", from `response.inferenceSource`; the trace line under it |
| Check, both directions | `HandoffCore` (Swift) | `src/core/check.ts` |
| Queue and send | Firestore with persistent cache | Firestore with persistent local cache |
| Cloud fallback policy | Remote Config, real-time: off removes the offer | Remote Config, real-time (`onConfigUpdate`): off removes the offer |
| Abuse protection | App Check: App Attest in Release builds; the Debug build shown here uses the debug provider | App Check (reCAPTCHA Enterprise; debug token on localhost) |
| Hospital board | none | Firestore listener. **No AI runs on the board.** |

### Files that call Firebase AI Logic

- iOS: [`ios/App/Services/AlertWriter.swift`](ios/App/Services/AlertWriter.swift): `FirebaseAI.firebaseAI(backend: .googleAI())`, `generativeModelSession(model: .hybridModel(primary: .systemModel(), secondary: .geminiModel(name:)))`, `session.respond(to:)`
- Web: [`web/src/services/ai.ts`](web/src/services/ai.ts): `getAI`, `getGenerativeModel` with `InferenceMode`, `initializeDeviceModel`, `generateContent`, `response.inferenceSource`

### One prompt, one format, one rule set

Both clients bundle the same files from [`shared/`](shared):

- `alert-format.json`: the ten fields in protocol order
- `prompts/alert-prompt.txt`: the prompt with one worked example, about 700 tokens with a note and the answer (the cap is 1,500)
- `check-rules.json`: synonyms (for example "pulse ox" and "pulse oximetry"), the listed terms the check watches, negations, vital-sign labels, and the words shown for each kind of flag
- `check-tests.json`, `parse-tests.json`: test vectors that **both** implementations must pass
- `scenarios/scenarios.json`: four curated scenarios (stroke, trauma, STEMI, and a dictated stroke note, T-04, that the iPhone's on-device model does not write cleanly: blocked by the check in 5 of 5 measured runs) and the curated update to the stroke scenario
- `limit-tests.json`: vectors for the length limits of the Firestore rules (a field over 500 characters or a note over 4,000 locks "Confirm and send" and is named), the message for a write the server refused, and the diagnosis that development builds save locally
- `ride-tests.json`: vectors for the ride line: positions, the "not sent for N min" label, the now marker
- `trace-tests.json`: vectors for the badge text, the trace line and recognising a cloud quota refusal
- `update-tests.json`: vectors for merging an update, showing its changes and checking it over both notes

The model answers in labelled lines that the app parses, rather than JSON. On iOS, hybrid structured output is not documented yet, and the same prompt must run on both platforms.

On the iPhone the request uses greedy sampling (`FirebaseAI.GenerationOptions(sampling: .greedy)`), so on one OS version the same note gave the same alert in the measured runs; an iOS update can change the model and its answers. With the default random sampling the Apple model invented a value in some runs; the check caught those, but a repeatable answer is the better start.

### Measuring the on-device models

The raw answers of both on-device models can be collected without tapping through the app, and scored with the shared parser and check:

```bash
ios/scripts/measure-ios.sh out-ios.json 5        # connected, unlocked iPhone: builds, installs, runs each scenario 5 times
# Chrome: with "npm run dev" running, open http://localhost:5173/measure.html?runs=5 and save the JSON it shows
(cd web && npx vite-node scripts/score-outputs.ts ../out-ios.json)
```

The iPhone runner is compiled into Debug builds only (`-measure <runs>` launch argument). The score counts, per scenario, the runs that are clean, the runs the check blocks, and the runs with a fault that no flag reports (the number that has to stay at zero).

Latest iPhone measurement (2026-11-30, iPhone 16, iOS 27.2.1, prompt unchanged, 5 runs per scenario, one identical answer per scenario, 2.7 to 5.3 s): T-03 clean 5 of 5; T-01 blocked 5 of 5 (the glucose reading filed under Present condition); T-02 blocked 5 of 5 ("30s male" missing from Age and sex); T-04 blocked 5 of 5 (blood glucose dropped). The score counted no fault without a flag. Misplacements the check does not flag: T-01 files "no change en route" under Tests and treatment and repeats the ETA in Trend; T-02 repeats the vital signs under Present condition. Before the iOS update (2026-11-26 and 27) T-01 to T-03 were clean in the measured runs.

## Reproduce

Built on macOS 26.5 (Apple M4) with Xcode 26.2 and Node 25; the iPhone app was rebuilt on 2026-11-30 with Xcode 27.2 for iOS 27.2.1. On-device inference in Chrome requires Chrome Desktop 139 or later.

### Chrome (board and composer)

```bash
cd web
npm install
npm test          # check, parser, prompt, edit, time (shared vectors)
npm run dev       # http://localhost:5173 (board), /compose.html (composer)
```

For on-device inference in Chrome, enable `chrome://flags/#prompt-api-for-gemini-nano-multimodal-input` and restart Chrome. The composer shows the model state and offers the download.

### iPhone

Requirements: an iPhone with Apple Intelligence turned on (iOS 26 or later), with the device and Siri language matching and the model download finished.

```bash
cd ios
brew install xcodegen   # the project is generated from project.yml
xcodegen generate
open TwentyMileHandoff.xcodeproj   # select your team, run on the device
(cd HandoffCore && swift test)     # shared-vector tests for the Swift core
```

The iPhone app as built and shown here is the Debug build, and it uses the **App Check debug provider**, not App Attest (Release builds use App Attest). For the cloud to accept it, the debug token registered in the Firebase console must be on the device: put it into the gitignored file `ios/appcheck-debug-token.local` and run `ios/scripts/store-appcheck-token.sh` once (again after the app is deleted and reinstalled). The script hands the token to the app for one start; the app stores it where the debug provider of SDK 12.19.3 reads a stored token, and nothing prints it.

The Firebase Apple SDK is pinned to **12.19.3**. Version 13.0.0 removed `HybridModel`; its replacement requires iOS 27 and Xcode 27.

### Backend

`firebase.json` deploys the Firestore rules (a unit writes only its own alerts; the hospital reads all and may only acknowledge), the composite index, the Remote Config template (`cloud_fallback_enabled`) and Hosting.

## Limits, stated plainly

- No practicing paramedic has reviewed the product or its test cases.
- Abbreviations such as HR, RR and BP are not sourced from a protocol.
- The check works on numbers and on a listed vocabulary, in both directions. A free-text addition outside that vocabulary is not caught, and neither is a dropped word outside it; the words of her note that reached the alert are highlighted so she can see the rest. Numbers spoken as words ("one twelve") are not matched. Units and the signs "<", ">", "+" and "-" are not compared. "No diagnosis, no severity, no advice" is a prompt rule backed by that word list, not a guarantee. The medic confirms every alert before it is sent.
- The on-device measurements cover three curated notes on one iPhone 16 and a handful of other notes. On notes unlike the curated ones the Apple model still drops or misplaces values, and it has copied a phrase from the prompt's example; in the runs measured before 2026-11-30 the check flagged each of these. Its answers changed with iOS 27.2.1 (see "Measuring the on-device models").
- Short notes: the on-device model on the iPhone does not write a short update cleanly. For "GCS now 11, SBP 190, vomited once, ETA 15 min" after the stroke alert it copied a phrase and values from the prompt's example, or put vital signs outside Vital signs, in all 25 measured runs (2026-11-27, before the iOS update; five ways of passing the note to the model, 5 runs each). The check blocked every run. She then types the changed values into the fields, and the update says "Typed by medic".
- The ETA is what the medic states; there are no maps or vehicle tracking.
- The dead-zone figures used in the pitch describe one county (CISA REMCDP fact sheet, Gunnison County, Colorado).

## Sources

- Vermont Statewide EMS Protocols 2025, policy 8.3: https://www.healthvermont.gov/sites/default/files/document/eprip-2025-EMS-Protocols_0.pdf
- CISA REMCDP fact sheet (dead zones, Gunnison County): https://www.cisa.gov/sites/default/files/2024-05/24_0522_2023-remcdp-fact-sheet_final_508C.pdf
- Rural vs urban EMS intervals for suspected STEMI (PubMed 35380911): https://pubmed.ncbi.nlm.nih.gov/35380911/
- Firebase AI Logic hybrid inference: https://firebase.google.com/docs/ai-logic/hybrid/ios/get-started · https://firebase.google.com/docs/ai-logic/hybrid/web/get-started
