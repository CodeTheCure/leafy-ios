# Leafy for iOS — architecture

Leafy is a native SwiftUI app (iOS 17+, built with the iOS 26 SDK) plus a WidgetKit extension.
The Mac app lives in its own repo (`rivertide-leafy`), which also holds the product spec
(`docs/MOBILE.md`), the sync protocol (`docs/SYNC.md`) and the visual language (`docs/DESIGN.md`).
Dates and sizes the Mac can store are in `LeafyCore/Models/MacLimits.swift`.

## Layout

```
project.yml                 XcodeGen spec (synchronized folders: new files need no regeneration)
Config/                     xcconfigs (Secrets.xcconfig is gitignored), generated Info.plists, entitlements
Packages/
  LeafyCore/                pure logic shared by app, widgets and tests (macOS-testable with `swift test`)
    Models/                 synced record shapes (Note, Fact, Medication, DoseLog, SymptomLog, …) + RecordCodec
    Knowledge/              TextTokens, BM25, Passages/KnowledgeIndex (on-device RAG), SpeechMetrics
    Journal/                DoseSchedule (scheduled doses, states), Adherence, Severity words
    Art/                    PosePack (leafy-poses.json), LeafyAnimations (moods, blink, breathing), LeafyRenderer (CGImage), LeafyCue
    Support/                JSONValue, LeafyDates (ISO-8601 ms), LeafyIds, SyncOrder (last-writer-wins)
  LeafySync/                pure E2E crypto (AES-256-GCM, HKDF), Crockford base32 recovery keys, row sealing, merge helpers
  LeafyAssistantKit/        intent router + time grammar (ports of the Mac's router.ts/time-grammar.ts), emergency
                            wording, tool schemas, Claude / OpenAI-compatible wire formats + SSE parsing
Leafy/                      the app target (module `Leafy`)
  App/                      LeafyApp, RootView (tabs, sheets, onboarding cover), AppModel (navigation, deep links,
                            wiring), AppSettings (all preferences), SampleData (screenshots/tests only)
  Design/                   Components (cards, pill buttons, rows, empty states, banners), LeafySpriteView (animated)
  Store/                    StoredRecord (SwiftData, raw JSON column), LeafyStore (typed observable repository,
                            tombstones, sync hooks, export, wipe), KeychainStore
  AI/                       AIService + providers (Apple Foundation Models, Claude REST, Groq REST)
  Assistant/                AssistantSession (listen → router → agent → speak), speech in/out, tools, AssistantSheet
  Sync/                     SyncService (Supabase auth, key vault, push/pull/Realtime engine)
  Intents/                  App Intents, App Shortcuts (Siri), WidgetBridge (snapshot + widget inbox)
  Notifications/            NotificationScheduler (reminders, timers, doses, appointments; actions)
  LiveActivity/             LiveActivityController (ActivityKit: assistant phases, timers, next dose)
  Features/                 Today, Journal, Chat, Notes (+ Memory), Settings (+ Account), Onboarding
Shared/                     compiled into BOTH the app and the widget extension: AppGroup, LeafyTheme tokens,
                            LeafyPixelImage, activity attributes, widget snapshot, widget intents, leafy-poses.json
LeafyWidgets/               widget extension: Home/Lock Screen widgets, Live Activity UI, Control Center control
LeafyTests/                 app-hosted unit tests (`@testable import Leafy`)
```

## Data

- Every synced item is a `LeafyRecord` value type in `LeafyCore` whose JSON matches the desktop
  TypeScript shapes. `LeafyStore` persists each one as a `StoredRecord` row (SwiftData) holding
  the **raw JSON**; edits merge into the previous JSON so unknown fields (top-level and nested)
  survive. `nullableKeys` are written as `null`, `optionalKeys` are omitted when nil.
- Deletes are tombstones (`deleted = true`, JSON `{}`) so other devices learn about them. Clearing old
  history is local housekeeping and leaves no tombstone.
- Every write goes through one place that rolls back when it fails, returns `false` and tells the
  person. If the database can't be opened, the app shows `StorageProblemView` and saves nothing until it can.
- `LeafyStore` publishes typed arrays (`notes`, `medications`, `symptomLogs`, …) for SwiftUI and
  calls observers after each change (`StoreChange.origin` = local / remote / wipe). `AppModel.wire`
  connects observers to sync (local changes only), notifications and widgets.
- Last-writer-wins: `RecordVersion(modifiedAt, deviceId)`; newer wins, ties go to the larger device
  id — the same rule as the server's `push_records`.
- Secrets (AI keys, the sync data key, the sign-in session) live only in the Keychain
  (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`), never in SwiftData.

## Which dose a log counts for

`DoseSchedule` decides this for every screen, widget and reminder, so they always agree.

- A log that names its scheduled time counts for that dose. If the time doesn't line up any more, it
  counts for the nearest dose: within 12 hours after a time-zone change, or within 3 hours if the
  medicine was edited after the log was made.
- A log without a time counts for a dose from 1 hour before it to 3 hours after it. Otherwise it's
  shown as unscheduled.
- "Taken" on a reminder or widget is queued in `WidgetInbox` if it can't be saved yet, and the reminder
  goes away only once the tap is kept.

## Sync rules worth knowing

- Records use format v2: the encryption also covers who a record belongs to, its collection, id, change
  time, device and whether it's deleted, so the server can't alter or swap them. The Mac and
  Android apps use the same format and test vectors (`docs/SYNC.md` §3 in the Mac app's repo).
- Nothing is uploaded until the person has saved their first recovery key.
- The data on the phone has an owner. Signing in to a different account asks first: add this data to
  the new account, start fresh, or cancel.
- A pull that can't be saved keeps its position, so the same rows are asked for again. Rows this
  version can't read are asked for once more after an app update.
- Uploads stop at 200 records or about 4 MB. A download over 16 MB is dropped partway and asked for
  again with 5 rows, then 1, so very large documents can't use up the phone's memory
  (`SyncBoundedFetch`, `SyncPageSize`). Saved rows go straight into the lists on screen; the whole
  collection isn't read again for each page.
- Items longer than the Mac can store stay on the phone, and Account & sync says how many.
- AI keys are shared only while the person turns that on. Turning it off sends nothing.
- "Delete my account" calls the `delete_account()` function on the server, then signs out. What's on
  the phone stays.

## Lock Screen privacy

Widgets and Live Activities on the Lock Screen don't name medicines, timers, reminders or appointments,
or show what was said to Leafy, unless the person turns that on in Settings → Privacy (`Shared/LockScreenPrivacy.swift`).
Widgets on the Home Screen and in Today View do name them; the setting's text says so.

## Cross-module contracts

| Type | Purpose |
|---|---|
| `LeafyStore.shared` | read/write data: `save`, `saveAll`, `delete`, `logDose`, `setName`, `pendingRecords`, `markPushed`, `applyRemote`, `exportJSON`, `wipeLocal` |
| `AppModel.shared` | `selectedTab`, `journalSection`, `presentAssistant(listen:)`, `show(_:kind:)`, `handle(url:)` |
| `AppSettings.shared` | AI provider/model, voice (rate, end-of-speech silence 1–5 s, default 2.2), Leafy, privacy, accessibility |
| `AIService.shared` | `status`, `streamChat(system:messages:effort:onDelta:)` |
| `AssistantSession.shared` | `phase`, `transcript`, `reply`, `mood`, `startListening()`, `stopListening()`, `cancel()`, `submit(_:)` |
| `DictationService.shared` | on-device dictation for text fields: `start(onFinal:)`, `stop()`, `transcript`, `level` |
| `SyncService.shared` | `status`, `isConfigured`, `start(store:)`, `scheduleSync(reason:)`, `syncNow()`, `handle(url:)` |
| `NotificationScheduler.shared` | `configure()`, `requestAuthorization()`, `reschedule(store:)` |
| `LiveActivityController.shared` | `updateAssistant(phase:headline:detail:)`, `endAssistant(finalText:)`, `startTimer`, `refreshNextDose` |
| `WidgetBridge.shared` | `refresh(from:)`, `ingestInbox(into:)` |
| `VisitSummaryBuilder` | `text(store:now:)`, `makePDF(store:now:)` |
| `AccountSettingsView`, `SyncSetupView(onFinish:)` | account & sync UI (Settings and onboarding) |

## Deep links

`leafy://talk` (listen), `leafy://type`, `leafy://today`, `leafy://journal/{symptoms|medications|appointments}`,
`leafy://chat[/id]`, `leafy://notes[/reminders]`, `leafy://settings`, `leafy://auth-callback` (Supabase OAuth).

## Conventions

- Swift 5 language mode, minimal strict-concurrency; UI and store on the main actor.
- iOS 17 deployment target; iOS 18/26 APIs (Control widgets, Foundation Models, SpeechAnalyzer)
  behind `#available` with graceful fallbacks.
- Design tokens only (`Color.lf*`, `LeafyRadius`, `LeafySpacing`, `LeafyMotion`); SF system fonts
  with Dynamic Type; text colors keep 4.5:1 contrast in both themes (`ContrastTests`); 44 pt targets; VoiceOver labels; Reduce Motion holds Leafy still.
- Copy is short, plain and honest. Leafy is not a doctor. Outward or destructive actions always confirm.
