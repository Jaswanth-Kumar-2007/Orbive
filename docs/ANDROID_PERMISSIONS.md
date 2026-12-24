# Android permissions and special access used by Orbive

| Access | Why | How granted | Notes |
|---|---|---|---|
| INTERNET, ACCESS_NETWORK_STATE | Call AI providers; report network type | install-time | |
| RECORD_AUDIO | Voice commands (system speech recognizer) | runtime dialog on first mic tap | Audio is handled by Android's recognizer; Orbive receives text |
| Display over other apps (SYSTEM_ALERT_WINDOW) | Floating orb | User enables in system settings (Settings tab opens the screen) | Apps cannot grant this to themselves |
| Foreground service (special use) + notification | Keeps the floating orb alive | install-time; visible notification with Stop | |
| Accessibility service | Type text, tap, scroll, press Back/Home in other apps, read visible text | **User enables Orbive in Android Settings > Accessibility** | Sideloaded apps: Settings > Apps > Orbive > menu > "Allow restricted settings" first. Never types into/reads password fields. Ignores all events; acts only on request. Google Play restricts this permission - Orbive is for personal/sideload use. |
| Package visibility `<queries>` (launcher intent) | List/launch installed apps | install-time | No QUERY_ALL_PACKAGES |

## Things Orbive deliberately cannot do (Android restrictions)
* Toggle Wi-Fi/Bluetooth/airplane mode silently (Android 10+) - it opens the settings screen.
* Send WhatsApp messages / place calls by itself - it prepares them; you tap Send / Call.
* Create calendar events silently - it opens the calendar pre-filled; you tap Save.
* Enable its own accessibility service or overlay permission.

## Not implemented yet
Call auto-answer (needs default-dialer role + InCallService), notification reading (NotificationListenerService), contact lookup, calendar reading.


## Notifications, calls and memory (added)

| Capability | Android mechanism | Who grants it | Notes |
|---|---|---|---|
| Read notifications | `NotificationListenerService` | You, in Settings > Notification access (vivo: may need "Allow restricted settings") | Kept in memory only (200 newest), never written to disk. Per-app exclusion. Content reaches an AI only if you ask the AI and that provider is allowed the `notifications` data class; after a read, only allowed providers get later requests in that conversation |
| Auto-answer / reject calls | `TelecomManager.acceptRingingCall/endCall` via a `PHONE_STATE` receiver | You, via runtime permissions `READ_PHONE_STATE`, `ANSWER_PHONE_CALLS`, `READ_CALL_LOG` | Off by default. Without READ_CALL_LOG the caller number is hidden, so "trusted numbers" mode answers nobody. Orbive never records or touches call audio. **Not tested on a real call.** Some makers restrict this API |
| Spoken replies | Android TextToSpeech | none | Uses the engine you chose in system settings |
| Memory | local secure storage | you | Only notes you add or explicitly ask Orbive to remember. Key/password/card-like text refused |

Still impossible by design: reading other apps' private data, bypassing permission prompts, recording calls, sending messages without you tapping Send.

## Calendar, reminders, files, media, research (added in 2.0 work)

| Feature | Android permission / access | Notes |
|---|---|---|
| Calendar tools | READ_CALENDAR, WRITE_CALENDAR (runtime) | Requested the first time a calendar tool runs. Deleting always asks. Event text is untrusted. |
| Reminders & scheduled actions | POST_NOTIFICATIONS (runtime), SCHEDULE_EXACT_ALARM (optional), RECEIVE_BOOT_COMPLETED | Without exact-alarm access Android may delay a reminder a few minutes; the tool reports `exact=false`. A scheduled action only posts a notification; tapping it queues the command as a task. Nothing runs unattended. |
| Files | One folder chosen with the system folder picker (SAF) | No storage permission. Paths are relative; `..` is rejected. Only plain-text reading. Delete is high risk. |
| Media / Maps / Spotify | None (media keys, intents). `media_now_playing` needs Notification access | Spotify search only opens the app; no account access. |
| Web research | INTERNET | Only public http(s) hosts (no localhost/private ranges). Page text is labelled untrusted. |
| Orb panel | Overlay permission (already needed for the orb) | Long-press the orb: status, Pause/Resume, Stop, Open. |

Each has its own switch in Settings > Permission center.
