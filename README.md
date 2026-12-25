# Leafy for iPhone

Leafy is a calm, voice-first helper for people living with brain fog, made by the nonprofit
**Code the Cure**. Talk to Leafy to log a symptom, mark a dose, set a reminder or ask about your own
notes, and keep a simple health journal to share with your care team.

It is the phone version of [Leafy for the computer](https://github.com/CodeTheCure/rivertide-leafy).
It works offline and without an account. Optional sync is end-to-end encrypted.

Leafy is not a doctor. It never diagnoses, and when something sounds urgent it says so first: contact
your care team or emergency services.

| Today | Journal | Talk to Leafy |
|---|---|---|
| ![Today](docs/screenshots/today.png) | ![Journal](docs/screenshots/journal.png) | ![Talk to Leafy](docs/screenshots/talk.png) |

More pictures are in [docs/screenshots](docs/screenshots).

## What it does

- **Today:** a big "Talk to Leafy" button, the next doses, the next appointment with questions to ask,
  today's symptoms and reminders. Calm mode shows only the talk button and the next thing to do.
- **Journal:** symptoms from 0 to 10 with words and a chart, medicines with a schedule and refill
  notes, and appointments with a two-week summary you can share as a PDF.
- **Chat:** ask about your own notes, facts, documents and journal. Answers show where they came from.
- **Notes:** notes, reminders and what Leafy remembers: facts, your own words, and documents you
  import or scan with the camera.
- **Everywhere else:** Siri and Shortcuts, a Live Activity in the Dynamic Island, Home Screen and Lock
  Screen widgets, a Control Center button, and reminders with "Taken", "Snooze" and "Done".

Leafy asks before it calls, texts, opens or shares anything.

## Build and run

You need a Mac with Xcode 26. The app runs on iOS 17 and later. On-device AI needs iOS 26 and an
iPhone with Apple Intelligence; without it, everyday commands still work.

```sh
open Leafy.xcodeproj
```

Pick the **Leafy** scheme and an iPhone, then press Run. This works with sync switched off.

- **To turn on sync and sign-in**, follow [docs/SETUP.md](docs/SETUP.md).
- **If you change `project.yml`**, run `xcodegen generate`
  ([XcodeGen](https://github.com/yonaskolb/XcodeGen) 2.45 or later). New Swift files don't need this.
- **For demos**, add launch arguments: `-leafySkipOnboarding -leafySampleData -leafyTab journal`. The
  sample data is invented.

## Test

```sh
(cd Packages/LeafyCore && swift test)
(cd Packages/LeafySync && swift test)
(cd Packages/LeafyAssistantKit && swift test)
```

```sh
xcodebuild test -project Leafy.xcodeproj -scheme Leafy \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```

If `xcodebuild` says it needs Xcode, run
`export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` first.

## Where things are

| Folder | What's inside |
|---|---|
| `Leafy/` | The app: screens, assistant, AI, storage, sync, notifications |
| `LeafyWidgets/` | Widgets, Live Activities, the Control Center button |
| `Shared/` | Code used by both of the above |
| `Packages/LeafyCore` | Records, search, dose schedules, Leafy's drawings |
| `Packages/LeafySync` | Encryption, recovery keys, merging |
| `Packages/LeafyAssistantKit` | Understanding commands, emergency wording, AI request formats |
| `docs/` | [Architecture](docs/ARCHITECTURE.md) and [setup](docs/SETUP.md) |

## Privacy

- Your data stays on the iPhone. Keys are kept in the Keychain and never leave this device in a backup.
- Speech is turned into text on the iPhone. The default AI also runs on the iPhone.
- Claude or Groq are used only if you add your own key and agree. Leafy then sends your request and
  the parts of your notes needed to answer it.
- Sync uploads only encrypted data. The server can't read it.
- The Lock Screen doesn't name your medicines or appointments unless you turn that on. Home Screen
  widgets do name them.
- Settings › Privacy can export everything, or delete everything on this iPhone. Settings › Account &
  sync can delete the account and its synced copies.

© Code the Cure
