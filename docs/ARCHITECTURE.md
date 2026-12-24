# Android AI Personal Assistant — Architecture Proposal

Status: **PROPOSAL — awaiting approval. No implementation code exists yet.**

## 1. Environment verification (this machine, 2026-12-23)

| Item | Result |
|---|---|
| Flutter | 3.41.9 stable, Dart 3.11.5 — OK |
| JDK | Temurin 17 (`JAVA_HOME` set) — OK for AGP 8.x |
| Android SDK | `%LOCALAPPDATA%\Android\Sdk`; platforms 34, 35, 36, 36.1; build-tools, cmdline-tools, NDK, emulator, system images present |
| Android licenses | **Not all accepted** — run `flutter doctor --android-licenses` before first build |
| `ANDROID_HOME` / `adb` on PATH | Not set / not on PATH (Flutter finds the SDK itself; `adb` lives in `platform-tools`; add to PATH for convenience) |
| Chrome | Missing (irrelevant — Android-only project) |
| Connected devices | 2 reported by Flutter (type not yet checked; a **real phone is required** for call/accessibility/notification features) |
| Repo | Parent folder `KDE` holds unrelated projects and is not a git repo. This project lives in its own folder `android-ai-assistant/`; I will `git init` there on approval. |

## 2. Core principle: Brain / Skills / Hands

```
BRAIN (Dart)  ──plans──▶  SKILLS (Markdown + registry)  ──allowlisted tool calls──▶  HANDS (Kotlin)
```

* **Brain** knows nothing about Android or any app. It sees only a list of *tool schemas* the registry exposes.
* **Skills** are data (SKILL.md) bound by name to *registered tool IDs*. A skill can never add code or permissions.
* **Hands** are Kotlin modules behind one typed bridge. Each native action has its own validator; unknown actions are rejected.

Adding a skill = new folder + SKILL.md + (if new capability) one registered native/Dart tool. No change to the brain.

## 3. Architecture diagram

```mermaid
flowchart TB
  subgraph UI["Flutter UI (Material 3, Riverpod, GoRouter)"]
    Term[AI Terminal / Voice]
    ProvUI[Providers]
    SkillUI[Skills Manager]
    CallUI[Call Mgmt]
    AutoUI[Automation]
    SetUI[Settings / Privacy]
  end

  subgraph Brain["AI Brain (Dart, core/agent)"]
    Intent[Intent + Skill Selector]
    Planner[Planner]
    PlanVal[Plan Validator]
    Exec[Execution Engine<br/>cancel / progress / results]
    Confirm[Confirmation Gate]
  end

  subgraph Providers["Provider Manager (core/providers)"]
    Router[Router + Fallback Chain]
    DataPolicy[Data-Sharing Policy]
    OAI[OpenAI]
    ANT[Anthropic]
    GEM[Gemini]
    GRQ[Groq]
    OR[OpenRouter]
    CUS[Custom OpenAI-compat]
  end

  subgraph Skills["Skills System (lib/skills)"]
    Loader[Loader + YAML/MD Parser]
    Validator[Validator]
    Registry[Skill Registry<br/>+ Tool Registry]
    Creator[AI Skill Creator<br/>proposal only]
  end

  subgraph Sec["Security & Permissions"]
    Perm[Permission Manager]
    Allow[Tool Allowlist]
    Vault[SecureStore<br/>Keystore-backed]
  end

  subgraph Data["Local Storage"]
    DB[(Drift / SQLite<br/>history, memory, rules)]
  end

  subgraph Bridge["Android Bridge (Pigeon, typed)"]
    API[NativeRequest / NativeResult]
  end

  subgraph Native["Kotlin Hands"]
    Phone[phone: apps, intents, settings]
    Calls[calls: InCallService, Telecom]
    Notif[notifications: NotificationListener]
    A11y[accessibility: AccessibilityService]
    Contacts[contacts]
    Cal[calendar provider]
    PermN[permissions]
    BG[WorkManager + Foreground Service]
  end

  Term --> Intent
  Intent --> Router
  Router --> OAI & ANT & GEM & GRQ & OR & CUS
  DataPolicy -.gates.-> Router
  Intent --> Registry
  Planner --> PlanVal --> Allow
  PlanVal --> Perm
  PlanVal --> Confirm --> Exec
  Exec --> API --> Phone & Calls & Notif & A11y & Contacts & Cal & PermN
  Loader --> Validator --> Registry
  Creator --> Validator
  ProvUI --> Vault
  Exec --> DB
  AutoUI --> BG --> Exec
  Calls -. events .-> Exec
  Notif -. events .-> Exec
```

## 4. Key architectural decisions

1. **Pigeon over raw MethodChannel.** Generated, typed Dart/Kotlin interfaces; one `NativeRequest{skill, action, params}` → `NativeResult{status, data, errorCode}` envelope plus event streams (`EventChannel`) for calls/notifications.
2. **Tools, not code.** The model emits *tool calls* (JSON matching registered schemas). Never code, never raw channel names. Unknown tool → rejected before reaching native.
3. **Three-layer authorization:** (a) skill enabled? (b) Android permission/role granted? (c) tool sensitivity → confirmation required? Each layer enforced in Dart *and* re-validated in Kotlin.
4. **Structured results.** Success is decided by `NativeResult.status`, never by LLM text. Planner receives results as data for the next step.
5. **Provider abstraction.** `AiProvider` interface (`chat`, `stream`, `testConnection`, `listModels`) with per-vendor adapters on Dio. Failure taxonomy: `auth` (no retry, disable until key edited), `rateLimit` (backoff, then fallback), `quota` (fallback), `timeout/network` (retry once, fallback), `badRequest` (no fallback).
6. **Privacy gate on fallback.** Every request carries a `DataClassification` (none / notifications / contacts / messages …). A provider receives it only if the user has enabled that category *for that provider*. Otherwise the fallback is skipped and the user is told — never silent.
7. **Secrets:** `flutter_secure_storage` (EncryptedSharedPreferences, Keystore-backed AES key). Redaction layer applied to logs and history. SKILL.md validator rejects anything key-shaped.
8. **Skills as sandboxed data.** Frontmatter schema validated; `tools:` entries must exist in the Tool Registry; `permissions:` is *declarative display only* — grants only come from Android dialogs. Imported/AI-generated skills install disabled until the user reviews and approves; a skill that references a non-existent tool is flagged **non-functional**, not "installed OK".
9. **AI skill creation = proposal pipeline.** LLM drafts SKILL.md → validator + static risk report (requested tools, sensitivity, permissions) → user diff/approval. The "execution module" is *selected* from existing registered tools or a declarative intent template (e.g. "launch package X, open URI Y"); new native code requires a developer build. No arbitrary code execution.
10. **State/DI:** Riverpod providers wrap interfaces (`AiProvider`, `NativeBridge`, `SkillRepository`) so tests inject fakes — fakes only in tests, never in app builds.
11. **Storage:** Drift (SQLite) for conversations, task history, memory, automation rules. Memory has two tiers: ephemeral session context vs. user-approved persistent memory, each viewable/clearable.

## 5. Skill file format (proposed)

```markdown
---
name: call-management
version: 1.0.0
author: built-in
description: Detect, identify and (optionally) auto-answer calls under user-defined rules.
platforms: [android]
min_sdk: 29
permissions: [READ_CONTACTS, ANSWER_PHONE_CALLS, ROLE_DIALER]   # informational; never auto-granted
capabilities: [call.get_state, call.answer, call.reject, call.set_policy]
tools: [call.get_state, call.answer, call.reject, call.set_policy]  # must exist in Tool Registry
requires: [phone-control]        # dependencies
sensitivity: high                # drives confirmation defaults
---
# Instructions
(when to use, how to chain tools, what to refuse)
# Safety restrictions
(no recording; auto-answer only if user enabled and caller is trusted)
```

## 6. Folder structure

```
android-ai-assistant/
├── docs/                      ARCHITECTURE.md, ANDROID_LIMITATIONS.md, per-module docs
├── skills/                    built-in skills (bundled as Flutter assets)
│   ├── phone-control/SKILL.md
│   ├── call-management/SKILL.md
│   ├── notification-management/SKILL.md
│   ├── whatsapp/SKILL.md
│   ├── browser/SKILL.md
│   ├── calendar/SKILL.md
│   └── settings/SKILL.md
├── pigeons/bridge.dart        Pigeon schema → generates Dart + Kotlin
├── lib/
│   ├── main.dart  app.dart  router.dart
│   ├── core/
│   │   ├── agent/             intent, planner, plan_validator, agent_engine
│   │   ├── execution/         executor, task, cancel tokens, results, confirmation
│   │   ├── providers/         AiProvider iface, adapters, router, failure taxonomy, data policy
│   │   ├── permissions/       permission state, rationale, role checks
│   │   ├── security/          secure_store, redaction, tool_allowlist
│   │   ├── storage/           drift database, DAOs
│   │   └── memory/            session_memory, persistent_memory
│   ├── skills/
│   │   ├── models/  loader/  registry/  validator/  executor/  creator/
│   ├── services/
│   │   ├── ai/  android_bridge/  notifications/  speech/
│   └── features/
│       ├── home/ command_terminal/ conversations/ ai_providers/ skills_manager/
│       ├── phone_control/ call_management/ automation/ settings/
├── android/app/src/main/kotlin/<pkg>/
│   ├── bridge/    Pigeon impl + request validation
│   ├── phone/  calls/  accessibility/  notifications/  contacts/  calendar/  permissions/  background/
├── test/
│   ├── unit/ integration/ widget/
└── android/app/src/androidTest/   instrumented tests
```

## 7. Android-specific restrictions (and the supported alternative)

| Requirement | Restriction | Supported approach |
|---|---|---|
| Auto-answer calls | `TelecomManager.acceptRingingCall()` needs `ANSWER_PHONE_CALLS` (API 26+) and works only for calls the platform exposes to us; reliable control and caller screening need the **default dialer role** (`RoleManager.ROLE_DIALER`) + `InCallService`. Alternative: `CallScreeningService` (role `ROLE_CALL_SCREENING`) can only allow/reject/silence — **cannot answer**. | Offer two modes: (1) *Call screening* (reject/silence rules, no dialer swap); (2) *Full dialer* (user opts in to make the app default dialer; auto-answer via `InCallService`). Must ship real dialer UI basics to hold the role. Never claim it works without role. |
| Call audio | Third-party apps cannot capture the cellular call audio stream on modern Android. | Not implemented. No recording/transmission. |
| Notifications | `NotificationListenerService` requires user to enable in Settings; content may be hidden for sensitive notifications (Android 15 redacts OTP content from untrusted listeners). | Settings deep-link + rationale; per-app exclusion; OTP-redaction documented. |
| Accessibility | User must enable manually in Settings; **Google Play restricts** non-accessibility-tool use and requires a prominent disclosure + Permissions Declaration; Android 13+ "restricted settings" blocks sideloaded apps from enabling it until the user allows in App info. | Used only for user-initiated UI navigation; documented sideload steps; accessibility is *optional*, intents preferred. |
| Launching apps from background | Android 10+ blocks background activity starts. | Launch only from foreground UI or a user-visible notification/full-screen intent; scheduled tasks post an actionable notification. |
| Background work | Doze, App Standby, Android 12+ foreground-service start limits, Android 14 FGS types + permissions; exact alarms need `SCHEDULE_EXACT_ALARM`/`USE_EXACT_ALARM` rules. | WorkManager (≥15 min periodic, inexact); `AlarmManager` for user-approved exact times; event triggers only while listener services are bound/enabled. No "always-on" promise. |
| Messaging apps | WhatsApp has no public send API. | `ACTION_SEND` / `wa.me` deep link pre-fills text; **user taps Send**. Accessibility auto-tap is optional, off by default, confirmation-gated, and fragile across WhatsApp updates. |
| Settings changes | Most system settings (Bluetooth, Wi-Fi toggles) can't be changed by third parties on Android 10+. | Open the relevant `Settings.ACTION_*` screen; `WRITE_SETTINGS` only for the few permitted ones. |
| Package visibility | Android 11+ restricts app enumeration. | `<queries>` for launcher intents; avoid `QUERY_ALL_PACKAGES` (Play-restricted). |
| Contacts/Calendar | Runtime permissions, requested only when the skill is enabled. | Standard permission flow with rationale. |
| Speech | Needs `RECORD_AUDIO`; on-device vs. cloud recognizer differs by device. | `speech_to_text` plugin (system recognizer). |
| Play Store | Dialer role, accessibility, call log, SMS permissions all need declarations. | Target **sideload/personal release first**; Play compliance is a later, separate task. |

Version-specific notes will be maintained in `docs/ANDROID_LIMITATIONS.md` as features are tested on-device.

## 8. Phased roadmap

| Phase | Deliverable | Exit criterion |
|---|---|---|
| 1 | Flutter project, Kotlin package, Pigeon wired, Riverpod + GoRouter shell, Drift + secure storage, CI-less `flutter analyze/test` | App builds & installs; bridge `ping` round-trips on device |
| 2 | Terminal UI, provider manager, key CRUD, test-connection, model list, primary/fallback + data-sharing settings | Real chat streams from ≥2 providers; fallback test passes (unit + live) |
| 3 | Intent → plan → validate → confirm → execute pipeline with tool interface, cancel, progress, structured results | Engine runs multi-step plan against test tools |
| 4 | SKILL.md parser, validator, registry, enable/disable, dependency resolution, import/export | Built-in skills load; malformed/malicious skills rejected (tests) |
| 5 | Native: app discovery/launch, permission manager, settings screens, accessibility service | "Open WhatsApp", "Open Bluetooth settings" work on device |
| 6 | Call detection, screening, default-dialer + `InCallService` auto-answer, notification listener + AI summary | Trusted-caller auto-answer verified on real SIM device |
| 7 | WhatsApp (share/deep link), Browser, Calendar skills | Each demonstrated on device |
| 8 | AI skill creator proposal pipeline, versioning, rollback | Generated skill is validated, shown, installed only on approval |
| 9 | Persistent memory UI, automation rules, WorkManager schedules, history | Scheduled + event rule runs with logged results |
| 10 | Security review, battery profiling, instrumented tests, limitations doc, release build | Checklist signed off on ≥2 Android versions |

## 9. First minimal working milestone (M1)

"**Typed command → real action on the phone**, end to end, with everything real:"

1. Flutter app shell (Material 3, Riverpod, GoRouter) with Terminal + Providers screens.
2. One provider (OpenAI-compatible adapter, chosen by you) with key stored in Keystore-backed storage, connection test, streaming reply.
3. Skill system minimal slice: parse `phone-control/SKILL.md`, validate, register, expose tool `app.open`.
4. Engine: user text → LLM tool call → validation → execution → structured result → natural-language reply.
5. Kotlin `phone` module via Pigeon: list launchable apps, launch by package.
6. Tests: skill parser/validator, tool allowlist rejection, provider failure classification, engine with injected test provider; manual on-device check of "Open WhatsApp".

This proves all three layers (Brain, Skills, Hands) are independent before the harder call/notification work.

## 10. Open questions for you

1. Package name (e.g. `com.<you>.assistant`) and app name?
2. Target device / Android version for testing (call features need a real SIM phone)?
3. Which provider do you want first for M1 (OpenAI, Anthropic, Gemini, Groq…)?
4. Distribution: personal sideload only, or eventually Google Play (affects dialer/accessibility design)?
5. Minimum Android API — I propose **minSdk 29 (Android 10)**, targetSdk 35/36.
