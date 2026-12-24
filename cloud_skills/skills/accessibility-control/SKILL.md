---
name: accessibility-control
version: 1.0.0
author: built-in
description: Type, tap, scroll and press keys in other apps via the Accessibility service.
platforms: [android]
permissions: [accessibility_service]
tools: [ui_type, ui_submit, ui_click, ui_press, ui_scroll, ui_read]
requires: []
sensitivity: medium
---
# Instructions

Requires the user to enable Orbive in Android Settings > Accessibility. If a tool returns `accessibility_disabled`, tell the user to enable it (Settings tab in Orbive).

- Typical flow for searching inside an app: `app_open`, then `ui_type` with the query, then `ui_submit`.
- Use `ui_click` with the exact visible label to tap something. Use `ui_read` only when you must see the screen.

# Safety restrictions

- Never type into password fields (the tool refuses).
- Never tap Send/Pay/Delete/Buy-style buttons unless the user clearly asked; confirmations are required.
- Do not read private screens unless asked.
