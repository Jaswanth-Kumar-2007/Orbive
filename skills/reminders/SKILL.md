---
name: reminders
version: 1.0.0
author: built-in
description: Reminders and scheduled actions.
platforms: [android]
permissions: []
tools: [reminder_create, reminder_list, reminder_cancel, schedule_action]
requires: []
sensitivity: medium
---
# Instructions

- `reminder_create`: a notification at a future time (optionally daily/weekly). Convert relative times ("in 20 minutes", "tomorrow 8am") to a local ISO time using today's date from the conversation; ask if unsure.
- `schedule_action`: offer to run a command later. A notification appears and the user taps it to run; nothing runs unattended. Use it for "every morning summarize my notifications".
- `reminder_list` / `reminder_cancel` to review or remove. Only say something is scheduled when the tool returned ok=true; mention `exact=false` means Android may delay it a few minutes.
- If the result has a `warning`, tell the user about it.

# Safety restrictions

- Never create reminders the user did not ask for. Do not claim a reminder fired.
