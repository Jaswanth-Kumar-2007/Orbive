# Orbive v2.0.0

**Download:** `Orbive.apk` (Android 10 or newer). Installs over earlier versions without losing data.

- **New: Privacy mode.** One switch in Settings (also a "Privacy mode" button on the cursor notification) that stops everything Orbive does by itself: the cursor, the microphone and always-listening, notification reading, the AI call assistant, screen sharing, the website link and every background service. While it is on there is no cursor at all, commands are refused, and nothing runs in the background. Turning it off does not bring the cursor or always-listening back on its own.
- **Closing the app from Recents no longer leaves things running unnoticed.** If you want Orbive fully quiet, turn on Privacy mode.
- **The cursor no longer stays on screen** after you turn cursor mode off or quit the app, and the Stop tab goes away if the app closes mid-task.
- **Headset mode for calls.** With a USB-C headset or adapter connected, the call assistant keeps your audio route as it is instead of forcing the loudspeaker.
- **Approvals by voice and from the website.** When Orbive asks "Allow this action?", it now reads the question out and accepts a spoken or typed "yes" or "no" as well as the buttons. The website's live chat shows Approve and Deny while the phone is waiting (for the phone's own owner only).
- **Full command list.** See [COMMANDS.md](COMMANDS.md).

---

# Orbive v1.0.2

**Download:** `Orbive.apk` (Android 10 or newer). Installs over earlier 1.0 versions without losing data.

- **"Move to" is understood better.** When speech recognition hears it as "moto" or similar, the cursor still moves. "Go to" works the same way, for example "go to search".
- **The cursor no longer stays on screen.** Turning cursor mode off in Settings now removes it at once, even after you quit the app. The Stop tab is removed too if the app is closed in the middle of a task.
- **Full command list.** See [COMMANDS.md](COMMANDS.md).

---

# Orbive v1.0.1

**Download:** `Orbive-1.0.1.apk` (Android 10 or newer). Installs over v1.0.0 without losing data.

- **Settings backup.** Sign in and your settings are saved to your account and restored on a new install. AI keys, memories and call-assistant numbers are never uploaded.
- **Create an account in the app**, and reset a forgotten password.
- **New admin website.** Overview, user search, administrator roles, blocking, phone status, remote language and speech settings, and live chat.
- **Clearer privacy wording** about what is saved when you sign in and what administrators can see.

---

# Orbive v1.0.0

The first release of Orbive, a voice-first AI assistant that operates your Android phone for you. Talk or type in English, Telugu, Hindi or a mix.

**Download:** `Orbive-1.0.0.apk` (Android 10 or newer)

## Highlights

- **Say it, and it happens.** Open apps, search inside them, scroll, tap, type, change settings and read notifications by voice.
- **One plan, less AI use.** Your AI provider plans a whole request in one small text-only call, and the phone carries it out. Common commands need no AI at all.
- **A cursor you can steer.** It stays on screen and moves by voice: "nudge left", "next button", or "show grid" and then "box 14".
- **English, Telugu and Hindi.** Say "speak in Telugu" or choose a language in Settings.
- **Ready-made actions for more than 30 apps**, including WhatsApp, YouTube, Spotify, Gmail, Drive, Calendar, Instagram, Amazon and Swiggy.
- **Your choice of AI.** Gemini, OpenAI, Anthropic, Groq, OpenRouter or a compatible endpoint, using your own key.
- **You stay in control.** Messages are sent only after you say "continue", other risky actions ask first, and Orbive never pays or places orders.
- **Control from the website.** Sign in to send commands to your phone from a live chat, once the website is hosted.

## Install

1. Download the APK, open it, and allow installs from this source if Android asks.
2. Open Orbive and follow the Setup screen.
3. If Accessibility shows "Restricted setting", go to Settings > Apps > Orbive > menu > Allow restricted settings, then try again.
4. Add your AI provider key in the Providers tab.

If you have an earlier test version, uninstall it first. This release has a new signing key, so Android cannot update over it. Uninstalling erases Orbive's data on the phone, including saved provider keys and history.

## Please know before you use it

- **Administrators can see and control signed-in phones.** Signing in is optional, and signing out stops it.
- Banking and payment screens are never read, and call audio is never recorded.

## Known limits

- **AI call assistant is experimental.** It can answer listed callers, but Android does not let apps put sound into a call, so the caller may not hear Orbive and Orbive may not hear the caller.
- Tested on one phone, a vivo V2437 with Android 16. Other phones may behave differently.
- Voice commands in Telugu and Hindi, WhatsApp sending, website sign-in and live chat need more real-world testing.
- Some phones block apps from changing the volume.
- Only the menus and main labels are translated into Telugu and Hindi.
- An app update can move or rename buttons. Say "scan my apps" to learn them again.
