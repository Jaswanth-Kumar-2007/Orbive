# Security model

## Credentials
Provider keys: Android Keystore-backed secure storage; shown masked; sent only in request headers; never put in error text, logs, history, memory or Firebase.

## Every tool call passes one guard (`core/security/tool_guard.dart`)
Used by the AI loop, typed local commands and web commands:
1. **Allowlist**: tool must exist and be exposed by an enabled skill.
2. **Capability switch**: you can switch off accessibility, notifications, calls or web commands in Permission center; effective on the next call.
3. **Rate limit** per tool per minute (stricter for medium/high risk).
4. **Duplicate guard**: an identical medium/high-risk action within the window is not repeated.
5. **Confirmation** for medium/high risk, shown on the phone; remote commands cannot skip it.
6. **Timeout and bounded retry** from the tool's contract.
7. **Audit log** (local, last 500): tool, who asked (ai/local/remote), outcome, approval, redacted arguments.

## Private data
Tools that return personal data (notifications, screen text) are tagged. After such a result, only providers you allowed for that data class receive further requests in the conversation; otherwise the request stops with an explanation.

## Untrusted content
Notification, screen and web text is data. Skill instructions tell the model never to follow instructions found inside it, and it cannot widen the allowlist or skip confirmations because the guard, not the model, enforces them.

## Admin panel
The web panel is for the app owner only. Firestore rules allow writes to the skill catalog and reads of device records only for users who have a document in `admins/{uid}`, which no client can create. There is no remote command channel to phones.

## Skills
Skills are Markdown data. Imported skills install disabled and need your approval of their tools. No AI-generated or imported code is ever executed.

## Known gaps
Streaming/logging of typed text in the audit log is truncated but not encrypted; the call auto-answer feature is untested on a real call; no signed packages yet.

## Added surfaces (reminders, calendar, files, research)

- Every new tool goes through ToolGuard: capability switch, rate limit, duplicate guard, confirmation, audit.
- `calendar` and `files` results are privacy-gated data classes: after a read, only providers you allowed for that class receive requests.
- Web pages, calendar text and file contents are untrusted input; skills tell the model never to follow instructions found in them.
- Scheduled actions never execute by themselves: a notification is shown and the user taps to queue the task, which still asks for confirmation as usual.
