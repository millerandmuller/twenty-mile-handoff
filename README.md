# Twenty Mile Handoff

The hospital alert gets written during the dead zone and sends itself when the signal comes back.

A rural paramedic dictates or types what she sees while the ambulance has no signal. The iPhone writes the hospital pre-arrival alert **on the device**, in the field order a published state protocol lists, and queues it. When the signal returns, the alert appears on the receiving hospital's board in Chrome with an arrival countdown. The nurse taps "Acknowledge", and the medic sees it.

- **Hosted board and Chrome composer:** https://twenty-mile-handoff.web.app (board) · https://twenty-mile-handoff.web.app/compose (composer)
- **License:** Apache 2.0

> Scenarios are curated; there is no real patient. The product has had no clinical validation, and no ambulance service has tested it. The field order follows one state's published protocol (Vermont Statewide EMS Protocols 2025, policy 8.3).

## Why hybrid inference

The dead zone is working time. The model's task is short and structured: turn a note of a few hundred characters into ten labelled lines. That suits an on-device model, and it is exactly the work that otherwise waits for the signal. The cloud is a labelled fallback that asks first, and the service can switch it off.

| Principle | What the product does |
|---|---|
| Only what she said | The model restructures her words and adds nothing. A deterministic check flags every number and listed clinical term in the alert that is not in her input, and sending is blocked until she removes it or confirms "I said this". |
| The dead zone is working time | On-device is the primary model. Firestore offline persistence keeps written alerts as pending writes: "Queued: 1" is Firestore's own pending-write state, and the alert sends itself on reconnect. |
| No identifiers, by design | There is no field for name, birth date or address. The alert carries an age band and sex. |
| Every alert shows which model wrote it | The badge comes from the SDK's inference source (`response.inferenceSource` on web, `rawResponse.modelVersion` on iOS). |

## What runs where

| Step | iPhone (SwiftUI) | Chrome (TypeScript) |
|---|---|---|
| Dictation | Apple on-device speech recognition (`requiresOnDeviceRecognition`). This is speech-to-text, not generative inference. | none (typed input) |
| Writing the alert | **Firebase AI Logic** `HybridModel`: Apple Foundation Models on device as primary, Gemini in the cloud as secondary after consent | **Firebase AI Logic** hybrid mode: Gemini Nano on device (`ONLY_ON_DEVICE` before consent, `PREFER_ON_DEVICE` after) |
| Check "only what she said" | `HandoffCore` (Swift) | `src/core/check.ts` |
| Queue and send | Firestore with persistent cache | Firestore with persistent local cache |
| Cloud fallback policy | Remote Config, real-time | Remote Config, real-time (`onConfigUpdate`) |
| Abuse protection | App Check (App Attest; debug provider in development) | App Check (reCAPTCHA Enterprise; debug token on localhost) |
| Hospital board | none | Firestore listener. **No AI runs on the board.** |

### Files that call Firebase AI Logic

- iOS: [`ios/App/Services/AlertWriter.swift`](ios/App/Services/AlertWriter.swift): `FirebaseAI.firebaseAI(backend: .googleAI())`, `generativeModelSession(model: .hybridModel(primary: .systemModel(), secondary: .geminiModel(name:)))`, `session.respond(to:)`
- Web: [`web/src/services/ai.ts`](web/src/services/ai.ts): `getAI`, `getGenerativeModel` with `InferenceMode`, `initializeDeviceModel`, `generateContent`, `response.inferenceSource`

### One prompt, one format, one rule set

Both clients bundle the same files from [`shared/`](shared):

- `alert-format.json`: the ten fields in protocol order
- `prompts/alert-prompt.txt`: the prompt, about 520 tokens with a note and the answer (the cap is 1,500)
- `check-rules.json`: synonyms (for example "pulse ox" and "pulse oximetry") and the listed terms the check watches
- `check-tests.json`, `parse-tests.json`: test vectors that **both** implementations must pass
- `scenarios/scenarios.json`: the three curated scenarios (stroke, trauma, STEMI)

The model answers in labelled lines that the app parses, rather than JSON. On iOS, hybrid structured output is not documented yet, and the same prompt must run on both platforms.

## Reproduce

Built on macOS 26.5 (Apple M4) with Xcode 26.2 and Node 25. On-device inference in Chrome requires Chrome Desktop 139 or later.

### Chrome (board and composer)

```bash
cd web
npm install
npm test          # 43 tests: check, parser, prompt, time (shared vectors)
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

The Firebase Apple SDK is pinned to **12.19.3**. Version 13.0.0 removed `HybridModel`; its replacement requires iOS 27 and Xcode 27.

### Backend

`firebase.json` deploys the Firestore rules (a unit writes only its own alerts; the hospital reads all and may only acknowledge), the composite index, the Remote Config template (`cloud_fallback_enabled`) and Hosting.

## Limits, stated plainly

- No practicing paramedic has reviewed the product or its test cases.
- Abbreviations such as HR, RR and BP are not sourced from a protocol.
- The check works on numbers and on a listed vocabulary. A free-text addition outside that vocabulary is not caught. The medic confirms every alert before it is sent.
- The ETA is what the medic states; there are no maps or vehicle tracking.
- The dead-zone figures used in the pitch describe one county (CISA REMCDP fact sheet, Gunnison County, Colorado).

## Sources

- Vermont Statewide EMS Protocols 2025, policy 8.3: https://www.healthvermont.gov/sites/default/files/document/eprip-2025-EMS-Protocols_0.pdf
- CISA REMCDP fact sheet (dead zones, Gunnison County): https://www.cisa.gov/sites/default/files/2024-05/24_0522_2023-remcdp-fact-sheet_final_508C.pdf
- Rural vs urban EMS intervals for suspected STEMI (PubMed 35380911): https://pubmed.ncbi.nlm.nih.gov/35380911/
- Firebase AI Logic hybrid inference: https://firebase.google.com/docs/ai-logic/hybrid/ios/get-started · https://firebase.google.com/docs/ai-logic/hybrid/web/get-started
