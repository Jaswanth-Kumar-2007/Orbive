# Orbive roadmap

Status key: **done** = built and unit tested; **device** = also checked on the test phone; **todo** = not started.

## Done
- Providers, streaming, routing, privacy gate, shared ToolGuard, audit, capability switches
- Skills (manifests, import/export, approval, rollback), 14 built-in skills
- Task manager, event stream, Live Agent screen, pause/resume/steer/stop, orb panel
- Reminders, scheduled actions, **Automations screen** (time-based, plan + approval, run now)
- Calendar, media, maps, files (one SAF folder), web research
- Local no-AI commands incl. "show my tasks/automations", "run automation X"
- Web control (Firebase + React/Vite)

## Needs setup from you first
| Item | What is needed |
|---|---|
| Gmail read/search/draft | Google Cloud project, Gmail API enabled, OAuth consent screen with you as test user, Android client with this app's SHA-1 |
| Spotify account control | Spotify developer app (client id, redirect URI); Premium for playback control |
| Web control test | Firebase Auth user, Vercel deploy, authorised domain |
| Payments | Decided last, together |

## Large features, not started
1. Screen understanding with MediaProjection (screenshot -> vision model) and on-screen annotations. Needs a foreground service and a per-session system consent dialog.
2. Real-time voice conversation (continuous listening, interruption, VAD). Today voice is tap-to-speak.
3. Event-based automation triggers (notification arrives, charging, Wi-Fi, location). Time triggers exist.
4. Agent profiles and routines; multi-agent delegation.
5. MCP client and Android AppFunctions (research; AppFunctions need app support).
6. Drift database migration and a typed bridge (Pigeon models per skill) - internal quality work.
7. Remote dashboard upgrades: device pairing, remote approvals, revoke.
8. Home dashboard and theme options.
9. Proactive suggestions (opt-in, off by default).
