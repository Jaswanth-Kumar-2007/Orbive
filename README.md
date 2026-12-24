<p align="center"><img src="docs/banner.svg" alt="Orbive: talk to your Android phone and it does the work" width="100%"></p>

<p align="center">
  <a href="../../releases/latest"><img src="https://img.shields.io/badge/Download-Orbive.apk-FFFFFF?style=for-the-badge&logo=android&logoColor=white&labelColor=000000" alt="Download the APK"></a>
  <a href="RELEASE_NOTES.md"><img src="https://img.shields.io/badge/Release-v1.0.2-444444?style=for-the-badge&labelColor=000000" alt="Release v1.0.2"></a>
</p>
<p align="center">
  <img src="https://img.shields.io/badge/Flutter-02569B?logo=flutter&logoColor=white" alt="Flutter">
  <img src="https://img.shields.io/badge/Dart-0175C2?logo=dart&logoColor=white" alt="Dart">
  <img src="https://img.shields.io/badge/Kotlin-7F52FF?logo=kotlin&logoColor=white" alt="Kotlin">
  <img src="https://img.shields.io/badge/Android_10%2B-3DDC84?logo=android&logoColor=black" alt="Android 10+">
  <img src="https://img.shields.io/badge/Firebase-FFCA28?logo=firebase&logoColor=black" alt="Firebase">
  <img src="https://img.shields.io/badge/React-20232A?logo=react&logoColor=61DAFB" alt="React">
  <img src="https://img.shields.io/badge/Vite-646CFF?logo=vite&logoColor=white" alt="Vite">
  <img src="https://img.shields.io/badge/Vercel-000000?logo=vercel&logoColor=white" alt="Vercel">
</p>

# Orbive

**Like Skydive, for Android.** A voice-first AI assistant that operates your phone for you: it opens apps, searches, scrolls, taps, drafts messages and reads notifications, with an on-screen cursor showing every step. Speak or type in English, Telugu, Hindi or a mix. *Powered by KJK.*

`ai-agent` `voice-assistant` `voice-control` `phone-automation` `computer-use` `accessibility` `android` `flutter` `kotlin` `firebase` `gemini` `openai` `anthropic` `telugu` `hindi`

## Download

**[Get the latest APK](../../releases/latest)** (Android 10 or newer). Allow *Install unknown apps* for your browser or file manager, open the file, then follow the Setup screen. What changed: [release notes](RELEASE_NOTES.md).

## Features

| | |
|---|---|
| **Voice control** | Opens apps, searches inside them, scrolls, taps, types and changes phone settings. |
| **AI brain** | Plans a whole request in one small text-only AI call, then the phone carries it out. Common commands use no AI at all. |
| **Cursor you can steer** | Always on screen. "Nudge left", "next button", or "show grid" and then "box 14". |
| **Three languages** | English, Telugu and Hindi, including mixed speech. |
| **App actions** | Ready-made actions for more than 30 apps, from WhatsApp and YouTube to Drive and Swiggy. |
| **Your own AI key** | Gemini, OpenAI, Anthropic, Groq, OpenRouter or any OpenAI-compatible endpoint, with fallback between them. |
| **You approve** | Messages are sent only after you say "continue". Orbive never pays or places orders. |
| **Privacy shield** | Payment and identity data is removed before AI use, and banking screens are never read. |
| **Account backup** | Sign in to save your settings and restore them on a new install. Keys and memories are never uploaded. |
| **Admin website** | Users, roles, blocking, phone status, remote settings and live chat with each phone. |
| **Call assistant** | Experimental. Answers callers you list, with [a known limit](#ai-call-assistant). |

## An alternative to

Orbive covers some of the same ground as these. It is independent, and not affiliated with or endorsed by any of them.

| App | What it is | How Orbive differs |
|---|---|---|
| **OpenAI Skydive** | Voice control for the Mac | Runs on an Android phone, with the AI provider you choose |
| **Clicky, Open Skydive, OpenClicky** | Desktop assistants that see the screen or guide the cursor | Built for phones, and carries out the taps itself |
| **Mobilerun (DroidRun)** | A framework for controlling phones with an AI agent | A ready-to-use app with voice; no computer needed |
| **Google Assistant, Gemini, Bixby** | Built-in phone assistants | Shows a cursor you can steer, uses your own AI key, and supports mixed Telugu, Hindi and English |

## Tech stack

| Part | Built with |
|---|---|
| App | Flutter, Dart, Riverpod, GoRouter |
| Phone control | Kotlin, Android Accessibility and overlay services, Pigeon bridge |
| Voice | Android speech recognition and text-to-speech |
| AI | Gemini, OpenAI, Anthropic, Groq, OpenRouter, OpenAI-compatible endpoints |
| Accounts and data | Firebase Authentication, Cloud Firestore, Android Keystore |
| Admin website | React, Vite, Vercel |

## Screenshots

Taken on a vivo V2437 running Android 16.

<table>
<tr><td align="center"><img src="docs/images/commands.png" width="240" alt="Commands and results"><br>Commands and results</td><td align="center"><img src="docs/images/cursor-grid.png" width="240" alt="Numbered grid for the cursor"><br>Numbered grid for the cursor</td><td align="center"><img src="docs/images/app-control.png" width="240" alt="Opening a page inside another app"><br>Opening a page inside another app</td></tr>
<tr><td align="center"><img src="docs/images/providers.png" width="240" alt="AI providers and usage"><br>AI providers and usage</td><td align="center"><img src="docs/images/skills.png" width="240" alt="Skills"><br>Skills</td><td align="center"><img src="docs/images/settings.png" width="240" alt="Settings"><br>Settings</td></tr>
</table>

## How a command runs

```mermaid
flowchart LR
  A[You speak or type] --> B{Known command?}
  B -- Yes --> D[Phone does it]
  B -- No --> C[AI brain: one small call]
  C -- Plan --> D
  C -- Question or screen work --> E[Full assistant]
  D -- Step failed --> E
  E --> D
```

1. **On the phone, no AI.** Common commands in all three languages are recognised and carried out directly.
2. **The AI brain.** Anything else goes to your AI provider in one small text-only call. It returns a plan made of ready-made app actions, and the phone carries it out. No screen content is sent.
3. **The full assistant.** Used for questions, research and work that needs reading the screen, or to finish a plan when a step fails.

Every action, from any of the three, goes through the same guard: capability switches, rate limits, approvals and an activity log.

## Things to say

| Area | Examples |
|---|---|
| Apps | "open YouTube", "play Ilayaraja songs on YouTube", "search resume in Drive", "open stopwatch in clock" |
| Messages | "write a WhatsApp message to Ravi saying I am late". A message is only sent after you say "continue" |
| Cursor | "move the cursor up a bit", "nudge left", "move right 10 percent", "up and left", "next button", "nearest button", "go to search", "put it back", "keep moving down" then "stop" |
| Cursor by number | "show grid", then "box 14", then "click" |
| Phone | "scroll down", "go back", "turn on Bluetooth", "read my notifications", "battery" |
| Telugu | "యూట్యూబ్ ఓపెన్ చెయ్", "కర్సర్ పైకి జరుపు", "వెనక్కి వెళ్ళు" |
| Hindi | "व्हाट्सएप खोलो", "टॉर्च चालू करो", "नोटिफिकेशन पढ़ो" |
| Language | "speak in Telugu", "हिंदी में बात करो", "switch to English" |
| Control | "stop", "pause", "resume", "clear", "sleep" (and their Telugu and Hindi equivalents) |

The full list, checked against the app: **[COMMANDS.md](COMMANDS.md)**.

## Set up the app

1. Install the APK and open Orbive. The Setup screen lists each permission and opens the right system page.
2. **Display over other apps**: needed for the cursor, which then stays on until you turn cursor mode off.
3. **Accessibility**: needed to tap, type and scroll in other apps. If Android shows "Restricted setting", go to Settings > Apps > Orbive > menu > Allow restricted settings, then try again.
4. **Notification access**: needed to read notifications and to notice WhatsApp calls.
5. **Battery**: allow background use, or many phones will stop Orbive.
6. **Providers tab**: add an API key for Gemini, OpenAI, Anthropic, Groq, OpenRouter or any OpenAI-compatible endpoint. Keys are stored in the Android Keystore-backed secure store.
7. **Settings > Voice and language**: choose Automatic, English, Telugu or Hindi. With Automatic, the microphone listens in the phone's own language. Speech uses the phone's recogniser and voices, so install the Telugu or Hindi voice in Android's text-to-speech settings if it is missing.

## App support

Ready-made actions are in `appmaps/`, one JSON file per app:

- **Google:** Gmail, Maps, Calendar, Drive, Sheets, Classroom, Files, Photos, Messages, Play Store, Chrome, YouTube
- **Social and work:** WhatsApp, Instagram, LinkedIn, X, Discord, GitHub, Outlook, Substack, Strava
- **AI:** ChatGPT, Claude
- **Shopping and food:** Amazon, Flipkart, Swiggy, Zomato, Blinkit (search and browse only; Orbive never orders or pays)
- **Phone:** Phone, Clock, Camera, Gallery, vivo Music, plus Spotify

Other apps are handled through Accessibility by the full assistant. App updates can move or rename buttons; "scan my apps" re-learns their positions.

**Adding an app:** create `appmaps/<key>.json`, add the key to `_bundled` in `lib/services/appmap/app_map.dart`, and add its spoken name to `_appRules` in `lib/core/agent/local_commands.dart`. The AI brain picks it up automatically. Mark anything that sends or posts as `"risk": "high"` so it always asks. Do not add maps for banking or payment apps.

## Compatible Android versions and phones

| | |
|---|---|
| **Android version** | **Android 10 (API 29) or newer**, up to Android 16. Built for API 35. Android 9 and older are not supported. |
| **Processor** | 64-bit ARM (almost every phone since 2017), 32-bit ARM and x86_64. One APK covers all three. |
| **Size** | About 90 MB. |
| **Brands with setup help** | Samsung (One UI), Xiaomi / Redmi / POCO (HyperOS, MIUI), Realme, vivo / iQOO (Funtouch OS, OriginOS), OnePlus, OPPO (ColorOS), Google Pixel, and other Android phones (Motorola, Nothing, ASUS, Sony, Nokia, HMD, Lenovo, Tecno, Infinix, itel). |

Orbive uses standard Android APIs, finds buttons by label, and stores positions as fractions of the screen, so it is not tied to one model. The **Phone check** screen in the app shows your phone's brand, Android version and what is still to switch on, with the steps for your maker (battery limits, auto-start, restricted settings). Behaviour that differs by maker is described in `device_profiles/`, and what works on a phone is remembered on that phone.

**Tested on a real device: vivo V2437, Android 16.** The other brands above have setup guides but have **not** been tested on real phones, so some steps may differ on your model.

## AI call assistant

Orbive can answer calls from numbers you list, for normal and WhatsApp calls, greet the caller as an AI, and hang up by itself. Set it up under Settings > AI call assistant.

**Known limit:** Android does not let an app put sound into a phone call. The caller can only hear Orbive through your loudspeaker and microphone, and the phone's echo cancellation may remove that. Android also normally blocks apps from hearing the caller. Treat this feature as experimental. A dependable two-way AI call needs a telephony service with call forwarding, which is not included. Orbive never records call audio.

## Privacy and safety

- Payment and identity data is removed before anything goes to an AI provider, and banking and payment screens are never read.
- Personal data types (screen, notifications, files, calls and so on) are off for each provider until you allow them.
- Text from screens, web pages, messages and notifications is treated as information, never as instructions.
- Sending needs "continue"; other risky actions need approval on the phone. Commands from the website cannot give that approval.
- Signing in is optional. When you do, your email address, phone model, app settings and permission status are saved to Firebase. AI keys, memories and call-assistant numbers are not.
- **Control from website** is on by default once you sign in; turn it off on the Account screen. While it is on, you and administrators can send commands to this phone. **Administrators can also see every signed-in user's settings.** Tell your testers before they sign in.
- A setting changed from the website can never turn off a safety prompt.

## Build

Requirements: Flutter 3.41 or newer, JDK 17, Android SDK 36.

```bash
flutter pub get
flutter analyze
flutter test
flutter build apk --release
adb install -r build/app/outputs/flutter-apk/app-release.apk
```

Run `dart run pigeon --input pigeons/bridge.dart` after editing that file, and `flutter gen-l10n` after editing `lib/l10n/*.arb`.

### Firebase

Create a Firebase project, add an Android app with the package `com.kjk.orbit`, and put its `google-services.json` in `android/app/`. Enable Email/Password and Google sign-in, and add your signing key's SHA-1 and SHA-256. Then deploy the rules:

```bash
firebase deploy --only firestore:rules
```

**First administrator:** sign in once in the app or website, then set `role` to `admin` on `users/<uid>` in the Firebase console. After that, administrators manage everyone else from the website.

### Website

The admin and live chat website is in `web/` (React and Vite). Create `web/.env.local` with:

```ini
VITE_FIREBASE_API_KEY=
VITE_FIREBASE_AUTH_DOMAIN=
VITE_FIREBASE_PROJECT_ID=
```

```bash
cd web
npm install
npm run dev
npm run build
```

| Page | What an administrator can do |
|---|---|
| Overview | See users, phones online, and phones that need attention |
| Users | Search users, make or remove administrators, block or unblock, view settings, change language and speech |
| Live chat | Send commands to a phone and read its replies |
| Skills, Button maps | Publish skills and see learned buttons |

Everyone else sees only their own phones. A blocked user loses access to the website, settings backup and remote control.

To host it on Vercel, set the root directory to `web`, add the same three variables, and add the Vercel domain to Firebase Authentication > Settings > Authorized domains.

## Release checklist

- [ ] Create a release keystore and `android/key.properties` with `storeFile`, `storePassword`, `keyAlias` and `keyPassword`. Without it, the build is signed with the debug key. Back up the keystore: without it, users cannot update.
- [ ] Add the release key's SHA-1 and SHA-256 to Firebase, then download `google-services.json` again.
- [ ] Raise `version` in `pubspec.yaml`.
- [ ] Run `flutter analyze` and `flutter test`.
- [ ] Try sign-in, live chat, message sending and calls on a real phone.
- [ ] Test on at least one Samsung, one Xiaomi and one stock Android phone.
- [ ] Publish a privacy policy covering accessibility, notifications, calls and administrator access.
- [ ] Check that no secrets are in the commit: `.env*`, `google-services.json`, `key.properties` and keystores must stay out of git.

The Play Store restricts accessibility and call-log access, so publishing there needs a separate policy review.

## Project layout

| Path | What it holds |
|---|---|
| `lib/core/agent/` | On-phone commands, the AI brain, the planner and the full assistant |
| `lib/core/language/` | Languages, speech corrections, Telugu and Hindi commands |
| `lib/core/providers/` | AI providers, routing and fallback |
| `lib/core/security/` | Tool guard, privacy shield, secure storage |
| `lib/services/`, `lib/features/` | App maps, cursor and phone control, voice, screens |
| `android/app/src/main/kotlin/` | Accessibility, overlay cursor, calls, notifications, reminders |
| `appmaps/`, `skills/`, `device_profiles/` | App actions, skills and phone profiles |
| `web/`, `firestore.rules` | Website and database rules |

More detail is in `docs/`.

## Troubleshooting

| Problem | Try |
|---|---|
| Settings are not saved to the account | Check that you are signed in, online, and that the latest `firestore.rules` are deployed |
| No cursor | Allow "Display over other apps" and turn on cursor mode in Settings. Android hides it on some system settings pages |
| Taps do nothing | Turn Accessibility on again; Android can switch it off after an update |
| Volume does not change | Some phones, including the tested vivo, block apps from changing volume; use the volume buttons |
| No spoken voice | Raise the media volume and check that the language's voice is installed |
| Orbive stops in the background | Remove battery limits for Orbive |
| "Add an AI provider key" | Add a key in the Providers tab; simple commands work without one |

## If Play Protect blocks the install

Orbive is installed from this page, not from Google Play, and it asks for powerful access on purpose (accessibility, notification access, call answering) because that is how it controls the phone for you. Play Protect warns about any app outside Play that asks for those. The APK is signed with the Orbive release key, so you can check it is the real one: SHA-256 `4F:AD:4B:F5:F0:B5:05:51:36:59:41:92:67:34:A2:3D:82:F6:56:2D:CD:B8:DD:3E:FE:6F:14:B4:05:34:20:CB`.

1. When the warning appears, tap **More details**, then **Install anyway** (or **Scan app** first, then install).
2. If Android says a setting is restricted when you turn on Accessibility or Notification access, open **Settings → Apps → Orbive → ⋮ (top right) → Allow restricted settings**, then try again.
3. Only install the APK from this repository's Releases page.

## Star the repository

If Orbive is useful to you, please **[star this repository](../../stargazers)** ⭐. It helps other people find it.

## License

Released under the [MIT License](LICENSE). Copyright (c) 2026 Jaswanth Kumar.
